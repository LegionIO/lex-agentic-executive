# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/agentic/executive/runners/goals'

RSpec.describe Legion::Extensions::Agentic::Executive::Runners::Goals do
  subject(:runner) { described_class }

  let(:extension) { Legion::Extensions::Agentic::Executive }
  let(:cycle) { Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle }
  let(:args) { { tick: 3, started_at: '2026-12-18T18:00:00.123456789Z', prepare_only: false } }

  it 'revokes only the registration owned by the retiring host' do
    routes = Legion::Extensions::Agentic::Executive::Helpers::GoalRoutes
    previous = routes.context
    old = ->(**) { raise 'retired host' }
    current = ->(**) { { preparation: { status: :prepared } } }
    routes.context = old
    routes.context = current
    expect(routes.unbind!(context: old)).to be(false)
    expect(runner.advance(**args)).to include(success: true, status: :prepared)
    expect(routes.unbind!(context: current)).to be(true)
    expect(runner.advance(**args)).to include(success: false, status: :inactive)
  ensure
    routes.context = previous
  end

  it 'declares only advance, with no public route, tool or remote consumer' do
    expect(described_class.public_instance_methods(false)).to eq([:advance])
    expect(described_class.methods(false)).to be_empty
    expect(described_class.skip_routes).to eq([:advance])
    expect(extension.remote_invocable?).to be(false)
    expect(extension.mcp_tools?).to be(false)
  end

  it 'declares the local operation when the host supplies the definition DSL' do
    declarations = {}
    dsl = Module.new do
      define_method(:definition) { |name, **metadata| declarations[name] = metadata }
    end
    stub_const('Legion::Extensions::Definitions', dsl)
    local_runner = stub_const('Legion::Extensions::Agentic::Executive::Runners::Goals', Module.new)
    load 'legion/extensions/agentic/executive/runners/goals.rb'
    expect(local_runner.public_instance_methods(false)).to eq([:advance])
    expect(local_runner.methods(false)).to be_empty
    expect(local_runner.skip_routes).to eq([:advance])
    expect(declarations.keys).to eq([:advance])
    persisted = declarations.fetch(:advance).fetch(:outputs).select { |_name, field| field[:persist] == true }
    expect(persisted).to eq(success: { type: :boolean, persist: true }, status: { type: :symbol, persist: true })
    expect(declarations[:advance]).to include(
      remote_invocable: false, mcp_exposed: false,
      inputs: { tick: hash_including(required: true), started_at: hash_including(required: true),
                operation_id: hash_including(type: :string, required: false), prepare_only: hash_including(required: false) }
    )
  end

  it 'keeps the public completion symbols distinct from the host tracking status' do
    routes = Legion::Extensions::Agentic::Executive::Helpers::GoalRoutes
    previous = routes.context
    %i[planned drafted ready].each do |stage|
      routes.context = ->(**) { { initiative: { status: stage, stage: 'work' } } }
      expect(runner.advance(**args)).to include(success: true, status: stage)
    end
  ensure
    routes.context = previous
  end

  it 'skips a missing host and rejects non-tick input' do
    hide_const('Legion::Gaia')
    expect(cycle).not_to receive(:new)
    expect(runner.advance(**args)).to eq(success: false, status: :inactive)
    expect(runner.advance(**args, tick: 'bad')).to include(success: false)
    expect(runner.advance(**args, started_at: ' ')).to eq(success: false, status: :invalid)
    expect(runner.advance(**args, prepare_only: 'false')).to include(success: false)
  end

  context 'with a live host' do
    let(:host) { double('admitted goal operation') }

    before do
      hide_const('Legion::Gaia')
      allow(Legion::Extensions::Agentic::Executive::Helpers::GoalRoutes).to receive(:context).and_return(host)
      allow(host).to receive(:call)
    end

    it 'forwards only timing and mode from the job and returns the outcome of Executive' do
      mind = double('active mind')
      expect(mind).to receive(:prepare_next).once.and_return(status: :prepared, private_body: 'local content')
      expect(mind).not_to receive(:reserve_work)
      expect(host).to receive(:call).with(**args, operation_id: nil, task_id: 21, prepare_only: true) do |&operation|
        operation.call(mind: mind, lock: Mutex.new, ready: -> { true }, revision: -> { 'current' },
                       owner: ->(**) { raise 'unexpected authorization' }, ask: ->(**) { raise 'unexpected inference' })
      end
      result = runner.advance(**args, prepare_only: true, task_id: 21, owner: 'forged', ask: :forged, mind: 'forged')
      expect(result).to eq(success: true, status: :prepared, preparation: { status: :prepared })
    end

    it 'limits completion data to the stage receipt' do
      allow(host).to receive(:call).and_return(
        initiative: { status: :planned, stage: 'plan', request: 'private', claim: 'lease' }, raw: 'private'
      )
      expect(runner.advance(**args)).to eq(success: true, status: :planned, initiative: { status: :planned, stage: 'plan' })
    end

    it 'reports the committed outcome with timing and never interpolates caller or host payloads' do
      events = []
      allow(runner.log).to receive(:debug) { |&message| events << message.call }
      expect(runner.log).to receive(:info).with(a_string_matching(/\A\[executive\] action=advance status=planned tick=3 elapsed_ms=\d+\.\d+\z/))
      expect(runner.log).to receive(:warn).with(a_string_matching(/\A\[executive\] action=advance status=unexpected tick=3 elapsed_ms=\d+\.\d+\z/))
      allow(host).to receive(:call).and_return(
        { initiative: { status: :planned, request: 'private request' } }, nil,
        { initiative: { status: 'private status', stage: 'private stage', reason: 'private reason' } }
      )
      expect(runner.advance(**args, operation_id: 'private reference', task_id: 'private task')).to include(success: true)
      expect(runner.advance(**args)).to eq(success: false, status: :stale)
      expect(runner.advance(**args)).to include(success: false, status: 'private status')
      expect(events).to include(a_string_including('reason=no_current_work'))
      expect(events.join).not_to include('private')
    end

    it 'does nothing when the tick is no longer current' do
      expect(host).to receive(:call).with(**args, operation_id: nil, task_id: nil).and_return(nil)
      expect(runner.advance(**args)).to eq(success: false, status: :stale)
    end

    it 'allows no success relationships from a failed check or an incomplete attempt' do
      %i[deferred retry blocked replan stale failed].each do |stage|
        allow(host).to receive(:call).and_return(initiative: { status: stage })
        expect(runner.advance(**args)).to include(success: false, status: stage)
      end
    end

    context 'when Runner owns the task' do
      let(:task) { { task_id: 91, runner_class: runner.name, function: 'advance' } }

      before do
        stub_const('Legion::Context', Module.new)
        allow(Legion::Context).to receive(:current_task_context).and_return(task)
      end

      it 'reports a declined reservation as skipped and keeps the original nested disposition' do
        allow(host).to receive(:call).and_return(initiative: { status: :deferred })
        expect(runner.advance(**args, task_id: 91)).to eq(success: false, status: 'task.skipped', initiative: { status: :deferred })
      end

      it 'keeps a missing review out of tracked failures and preserves the operator reason' do
        result = { status: :blocked, stage: 'work', reason: :missing_review }
        allow(host).to receive(:call).and_return(initiative: result)
        expect(runner.advance(**args, task_id: 91)).to eq(success: false, status: 'task.skipped', initiative: result)
        expect(runner.advance(**args)).to include(success: false, status: :blocked, initiative: result)
      end

      it 'does not turn an empty preparation or stale wake into technical failure' do
        allow(host).to receive(:call).and_return(nil, { check: { status: :stale } }, { preparation: { status: :deferred } })
        expect(runner.advance(**args, task_id: 91)).to eq(success: false, status: 'task.skipped', reason: :stale)
        expect(runner.advance(**args, task_id: 91)).to eq(success: false, status: 'task.skipped', check: { status: :stale })
        expect(runner.advance(**args, task_id: 91)).to eq(success: false, status: 'task.skipped', preparation: { status: :deferred })
      end

      it 'preserves actual provider errors and failed checks even when the planner will try again' do
        %i[provider_missing error timeout busy].each do |reason|
          allow(host).to receive(:call).and_return(initiative: { status: :deferred, reason: reason })
          expect(runner.advance(**args, task_id: 91)).to eq(success: false, status: :deferred, initiative: { status: :deferred, reason: reason })
        end
        %i[retry replan blocked failed rejected].each do |status|
          allow(host).to receive(:call).and_return(initiative: { status: status })
          expect(runner.advance(**args, task_id: 91)).to eq(success: false, status: status, initiative: { status: status })
        end
      end

      it 'keeps stand-alone calls and unrelated task IDs on the existing public API' do
        allow(host).to receive(:call).and_return(initiative: { status: :deferred })
        expect(runner.advance(**args, task_id: 92)).to eq(success: false, status: :deferred, initiative: { status: :deferred })
        task[:function] = 'other'
        expect(runner.advance(**args, task_id: 91)).to include(status: :deferred)
        task.merge!(runner_class: 'Other', function: :advance)
        expect(runner.advance(**args, task_id: 91)).to include(status: :deferred)
        allow(Legion::Context).to receive(:current_task_context).and_return(nil)
        expect(runner.advance(**args, task_id: 91)).to include(status: :deferred)
      end
    end

    it 'runs only the locally authorized check without mixing another initiative or reporting private inputs' do
      mind = double('active mind')
      lock = Mutex.new
      claim = { owner: 'local owner', context_key: 'private project', proposal: { id: 'local draft' } }
      allow(mind).to receive(:prepare_next).and_return(release_check: claim)
      expect(mind).not_to receive(:reserve_work)
      committed = []
      local = lambda do |claim:|
        raise 'work ran in transaction' if lock.owned?

        committed << claim
        committed.one? ? :checked : :duplicate
      end
      allow(host).to receive(:call) do |&operation|
        operation.call(mind: mind, lock: lock, ready: -> { true }, revision: -> {}, release_check: local,
                       owner: ->(owner:) { owner == 'local owner' }, ask: ->(**) { raise 'unexpected inference' })
      end
      forged = { release_check: ->(**) { raise 'executed an untrusted argument' }, success: true, method: 'other', claim: { owner: 'outsider' } }
      expect(runner.advance(**args, **forged)).to eq(success: true, status: :checked, check: { status: :checked })
      expect(committed).to eq([claim])
      expect(runner.advance(**args, **forged)).to eq(success: false, status: :stale, check: { status: :stale })
    end

    it 'rejects a revoked owner and a missing local capability even when a job supplies its own' do
      mind = double('active mind', prepare_next: { release_check: { owner: 'held' } })
      forbidden = ->(**) { raise 'unauthorized execution' }
      capability = forbidden
      allow(host).to receive(:call) do |&operation|
        operation.call(mind: mind, lock: Mutex.new, ready: -> { true }, revision: -> { 'active' },
                       owner: ->(**) { false }, ask: forbidden, release_check: capability)
      end
      expect(runner.advance(**args)).to include(success: false, status: :stale)
      capability = nil
      expect(runner.advance(**args, release_check: forbidden)).to include(success: false, status: :deferred)
    end

    it 'lets Runner receive the original exception and call site' do
      failure = NoMethodError.new('missing goal method')
      allow(host).to receive(:call) { raise failure, cause: IOError.new('original cause') }
      expect { runner.advance(**args) }.to raise_error(NoMethodError) do |error|
        expect(error).to equal(failure)
        expect(error.message).to include('missing goal method')
        expect(error.cause.message).to eq('original cause')
        expect(error.backtrace.first).to include('goals_spec.rb')
      end
    end
  end
end
