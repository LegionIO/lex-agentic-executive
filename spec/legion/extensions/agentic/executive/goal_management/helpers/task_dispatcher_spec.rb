# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/constants'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal'
require 'legion/extensions/agentic/executive/goal_management/helpers/task_dispatcher'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::TaskDispatcher do
  subject(:dispatcher) { described_class.new }

  let(:goal_hash) do
    {
      id:      'goal-123',
      content: 'ensure safety monitors are healthy',
      domain:  :safety,
      status:  :active
    }
  end

  let(:unknown_domain_goal) do
    { id: 'goal-999', content: 'do something', domain: :unknown_domain, status: :active }
  end

  let(:nil_domain_goal) do
    { id: 'goal-nil', content: 'no domain', domain: nil, status: :active }
  end

  describe '#dispatch_goal' do
    context 'when the domain has no runner mapping' do
      it 'returns dispatched: false with reason :no_runner' do
        result = dispatcher.dispatch_goal(goal: unknown_domain_goal)
        expect(result[:dispatched]).to be false
        expect(result[:reason]).to eq(:no_runner)
      end

      it 'includes the domain in the response' do
        result = dispatcher.dispatch_goal(goal: unknown_domain_goal)
        expect(result[:domain]).to eq(:unknown_domain)
      end

      it 'includes goal_id in the response' do
        result = dispatcher.dispatch_goal(goal: unknown_domain_goal)
        expect(result[:goal_id]).to eq('goal-999')
      end
    end

    context 'when domain is nil' do
      it 'returns dispatched: false' do
        result = dispatcher.dispatch_goal(goal: nil_domain_goal)
        expect(result[:dispatched]).to be false
      end
    end

    context 'when the runner class is not loaded' do
      it 'returns dispatched: false' do
        result = dispatcher.dispatch_goal(goal: goal_hash)
        expect(result[:dispatched]).to be false
      end
    end

    context 'when Legion::Runner is available' do
      before do
        stub_const('Legion::Runner', Module.new)
        allow(Legion::Runner).to receive(:run).and_return(success: true, status: 'task.completed', task_id: 'task-abc', result: { success: true, measured: true })

        stub_const('Legion::Extensions::MindGrowth::Runners::Monitor', Module.new { def self.review_outcomes(**); end })
      end

      it 'dispatches a leaf goal and returns task_id' do
        expect(dispatcher.log).to receive(:info).with(a_string_including('function=review_outcomes status=completed elapsed_ms='))
        result = dispatcher.dispatch_goal(goal: goal_hash)
        expect(result[:success]).to be true
        expect(result[:task_id]).to eq('task-abc')
        expect(Legion::Runner).to have_received(:run).once.with(
          runner_class: 'Legion::Extensions::MindGrowth::Runners::Monitor', function: :review_outcomes,
          args: {}, generate_task: true, check_subtask: true
        )
        expect(result[:dispatched]).to be true
      end

      it 'keeps queued work pending and suppresses private task references' do
        allow(Legion::Runner).to receive(:run).and_return(success: true, status: 'task.queued', task_id: 'private task')
        expect(dispatcher.log).not_to receive(:info)
        expect(dispatcher.log).not_to receive(:warn)
        expect(dispatcher.log).to receive(:debug) do |&message|
          expect(message.call).to match(/\A\[task_dispatcher\] action=dispatch function=review_outcomes status=pending elapsed_ms=\d+\.\d+\z/)
        end
        expect(dispatcher.dispatch_goal(goal: goal_hash)).to include(dispatched: true, success: false, task_id: 'private task')
      end

      it 'includes runner_mapping in the response' do
        result = dispatcher.dispatch_goal(goal: goal_hash)
        expect(result[:runner_mapping]).to eq('Legion::Extensions::MindGrowth::Runners::Monitor')
      end

      it 'dispatches cognition goals to the current MindGrowth analyzer runner' do
        stub_const('Legion::Extensions::MindGrowth::Runners::Analyzer', Module.new)
        result = dispatcher.dispatch_goal(goal: goal_hash.merge(domain: :cognition))

        expect(result[:dispatched]).to be true
        expect(result[:runner_mapping]).to eq('Legion::Extensions::MindGrowth::Runners::Analyzer')
        expect(Legion::Runner).to have_received(:run).once.with(
          runner_class: 'Legion::Extensions::MindGrowth::Runners::Analyzer', function: :recommend_priorities,
          args: {}, generate_task: true, check_subtask: true
        )
      end

      it 'waits for technical evidence when an older Monitor cannot read receipts' do
        stub_const('Legion::Extensions::MindGrowth::Runners::Monitor', Module.new { def self.health_check(extension:, **); end })
        expect(dispatcher.dispatch_goal(goal: goal_hash)).to include(dispatched: false, reason: :review_unavailable)
        expect(Legion::Runner).not_to have_received(:run)
      end

      it 'does not accept a completed status alone as a safety measurement' do
        allow(Legion::Runner).to receive(:run).and_return(success: true, status: 'task.completed', task_id: 7, result: { success: true })
        expect(dispatcher.dispatch_goal(goal: goal_hash)).to include(dispatched: false, reason: :insufficient_evidence)
      end

      it 'includes goal_id in the response' do
        result = dispatcher.dispatch_goal(goal: goal_hash)
        expect(result[:goal_id]).to eq('goal-123')
      end

      it 'sets success: false when runner does not return task.completed status' do
        allow(Legion::Runner).to receive(:run).and_return(success: false, status: 'task.failed', task_id: nil, result: {})

        result = dispatcher.dispatch_goal(goal: goal_hash)
        expect(result[:dispatched]).to be true
        expect(result[:success]).to be false
      end
    end

    context 'when a client_class domain is used (introspection)' do
      let(:introspection_goal) do
        { id: 'goal-456', content: 'check volition', domain: :introspection, status: :active }
      end

      it 'reports an absent optional Learning client as unavailable' do
        hide_const('Legion::Extensions::Agentic::Learning::Curiosity::Client')
        expect(dispatcher.dispatch_goal(goal: goal_hash.merge(domain: :perception))).to include(dispatched: false, reason: :runner_not_loaded)
      end

      it 'runs the real local client without creating a synthetic task' do
        result = dispatcher.dispatch_goal(goal: introspection_goal)
        expect(result).to include(dispatched: true, success: true, task_id: nil)
        expect(result[:result]).to include(intention_stats: include(total: 0))
      end
    end
  end

  describe 'DOMAIN_RUNNERS constant' do
    it 'defines a safety mapping' do
      expect(described_class::DOMAIN_RUNNERS).to have_key(:safety)
    end

    it 'defines a cognition mapping' do
      expect(described_class::DOMAIN_RUNNERS).to have_key(:cognition)
    end

    it 'defines a perception mapping' do
      expect(described_class::DOMAIN_RUNNERS).to have_key(:perception)
    end

    it 'defines an introspection mapping' do
      expect(described_class::DOMAIN_RUNNERS).to have_key(:introspection)
    end

    it 'is frozen' do
      expect(described_class::DOMAIN_RUNNERS).to be_frozen
    end

    it 'safety mapping has a runner_class' do
      expect(described_class::DOMAIN_RUNNERS[:safety]).to have_key(:runner_class)
    end

    it 'introspection mapping has a client_class' do
      expect(described_class::DOMAIN_RUNNERS[:introspection]).to have_key(:client_class)
    end

    it 'all mappings have a function' do
      described_class::DOMAIN_RUNNERS.each_value do |mapping|
        expect(mapping).to have_key(:function)
      end
    end

    it 'all mappings have an args_builder callable' do
      described_class::DOMAIN_RUNNERS.each_value do |mapping|
        expect(mapping[:args_builder]).to respond_to(:call)
      end
    end
  end
end
