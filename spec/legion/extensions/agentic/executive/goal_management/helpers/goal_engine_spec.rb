# frozen_string_literal: true

require 'timeout'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalEngine do
  subject(:engine) { described_class.new }

  it 'reports the original cache failure and backtrace while retaining empty recovery' do
    failure = IOError.new('synthetic caching failure')
    failure.set_backtrace(['/synthetic/cache-origin.rb:1'])
    original_backtrace = failure.backtrace.dup
    persistence = instance_double(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence)
    allow(persistence).to receive(:load_all).and_raise(failure)
    allow(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence).to receive(:new).and_return(persistence)
    expect_any_instance_of(described_class).to receive(:handle_exception) do |_engine, error, level:, operation:, **|
      expect(error).to equal(failure)
      expect(error.backtrace).to eq(original_backtrace)
      expect(level).to eq(:warn)
      expect(operation).to eq(:rehydrate_from_cache)
    end
    expect(engine.goals).to be_empty
  end

  def add_active_goal(content: 'goal', domain: :general, priority: 0.5, **)
    result = engine.add_goal(content: content, domain: domain, priority: priority)
    engine.activate_goal(goal_id: result[:goal][:id])
    result[:goal][:id]
  end

  context 'with the native isolated goal cache' do
    around do |example|
      previous = ENV.fetch('LEGION_MODE', nil)
      ENV['LEGION_MODE'] = 'lite'
      Legion::Cache.setup
      raise 'Expected isolated in-memory cache' unless Legion::Cache.using_memory?

      example.run
    ensure
      Legion::Cache.shutdown
      ENV['LEGION_MODE'] = previous
    end

    it 'persists assignment, terminal outcome and parent progress without cache I/O under the owner mutex' do
      parent = engine.add_goal(content: 'parent')[:goal][:id]
      child = engine.add_goal(content: 'child', parent_id: parent)[:goal][:id]
      engine.activate_goal(goal_id: child)
      owner_mutex = engine.instance_variable_get(:@mutex)
      %i[get set cas delete].each do |operation|
        allow(Legion::Cache).to receive(operation).and_wrap_original do |original, *args, **kwargs, &block|
          expect(owner_mutex.owned?).to be(false)
          original.call(*args, **kwargs, &block)
        end
      end

      expect(engine.assign_task_to_goal(goal_id: child, task_id: 9, runner_mapping: 'Example::Runner'))
        .to include(success: true, task_id: 9)
      expect(engine.update_from_task_event(task_id: 9, status: 'task.completed', result: { success: true }, runner_class: 'Example::Runner'))
        .to include(found: true, new_status: :completed)
      restored = described_class.new
      expect(restored.goals.fetch(child).status).to eq(:completed)
      expect(restored.goals.fetch(parent).progress).to eq(1.0)
    end

    it 'retains the latest accepted state when an earlier prepared save reaches the cache later' do
      id = add_active_goal
      interleaved = false
      dispositions = []
      allow(engine.instance_variable_get(:@persistence)).to receive(:save_goal).and_wrap_original do |original, snapshot, &accepted|
        original.call(snapshot, &accepted).tap { |committed| dispositions << [snapshot[:status], committed] }
      end
      %i[set cas].each do |operation|
        allow(Legion::Cache).to receive(operation).and_wrap_original do |original, key, *args, **kwargs, &block|
          if key.end_with?("goal:#{id}") && !interleaved
            interleaved = true
            expect(engine.block_goal(goal_id: id)).to include(success: true)
          end
          original.call(key, *args, **kwargs, &block)
        end
      end

      expect(engine.advance_progress(goal_id: id, amount: 0.3)).to include(success: true)
      expect(interleaved).to be(true)
      restored = described_class.new.goals.fetch(id)
      expect(restored.status).to eq(:blocked)
      expect(restored.progress).to eq(0.3)
      expect(dispositions).to include([:blocked, true], [:active, false])
    end

    it 'does not restore a goal removed from the owner while its prepared save waits' do
      id = add_active_goal
      persistence = engine.instance_variable_get(:@persistence)
      interleaved = false
      %i[set cas].each do |operation|
        allow(Legion::Cache).to receive(operation).and_wrap_original do |original, key, *args, **kwargs, &block|
          if key.end_with?("goal:#{id}") && !interleaved
            interleaved = true
            engine.instance_variable_get(:@mutex).synchronize { engine.goals.delete(id) }
            expect(persistence.delete_goal(id)).to be_truthy
          end
          original.call(key, *args, **kwargs, &block)
        end
      end

      engine.advance_progress(goal_id: id, amount: 0.3)
      expect(interleaved).to be(true)
      expect(persistence.load_goal(id)).to be_nil
      expect(persistence.load_all).to be_empty
    end

    it 'does not replace the current same-ID object with a prior object snapshot' do
      id = add_active_goal
      persistence = engine.instance_variable_get(:@persistence)
      interleaved = false
      %i[set cas].each do |operation|
        allow(Legion::Cache).to receive(operation).and_wrap_original do |original, key, *args, **kwargs, &block|
          if key.end_with?("goal:#{id}") && !interleaved
            interleaved = true
            replacement = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal.from_h(
              hash: engine.goals.fetch(id).to_h.merge(content: 'replacement')
            )
            engine.instance_variable_get(:@mutex).synchronize { engine.goals[id] = replacement }
            expect(persistence.save_goal(replacement.to_h)).to be_truthy
          end
          original.call(key, *args, **kwargs, &block)
        end
      end

      engine.advance_progress(goal_id: id, amount: 0.3)
      expect(interleaved).to be(true)
      expect(described_class.new.goals.fetch(id).content).to eq('replacement')
    end

    it 'rechecks deleted ownership at the index callback after the record write' do
      id = add_active_goal
      persistence = engine.instance_variable_get(:@persistence)
      interleaved = false
      dispositions = []
      allow(persistence).to receive(:save_goal).and_wrap_original do |original, snapshot, &accepted|
        original.call(snapshot, &accepted).tap { |committed| dispositions << committed }
      end
      allow(Legion::Cache).to receive(:cas).and_wrap_original do |original, key, **kwargs, &block|
        if key.end_with?(':index') && !interleaved
          interleaved = true
          engine.instance_variable_get(:@mutex).synchronize { engine.goals.delete(id) }
          expect(persistence.delete_goal(id)).to be_truthy
        end
        original.call(key, **kwargs, &block)
      end

      engine.advance_progress(goal_id: id, amount: 0.3)
      expect(interleaved).to be(true)
      expect(dispositions).to eq([false])
      expect(persistence.load_goal(id)).to be_nil
      expect(persistence.load_all).to be_empty
    end
  end

  describe '#add_goal' do
    it 'keeps the configured admission limit when unrelated goal construction overlaps' do
      capacity = Legion::Extensions::Agentic::Executive.settings[:goal_management][:max_goals]
      (capacity - 1).times { engine.add_goal(content: 'synthetic occupied slot') }
      entered = Queue.new
      release = Queue.new
      goal_class = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal
      allow(goal_class).to receive(:new).and_wrap_original do |original, **arguments|
        if arguments[:content] == 'synthetic first candidate'
          entered << true
          release.pop
        end
        original.call(**arguments)
      end

      first = Thread.new { engine.add_goal(content: 'synthetic first candidate') }
      Timeout.timeout(5) { entered.pop }
      second = Thread.new { engine.add_goal(content: 'synthetic second candidate') }
      expect(second.join(5)).to equal(second)
      release << true
      expect(first.join(5)).to equal(first)
      expect([first.value, second.value].count { |result| result[:success] }).to eq(1)
      expect(engine.goals.size).to eq(capacity)
    ensure
      release << true if release
      [first, second].compact.each { |thread| thread.kill unless thread.join(5) }
    end

    it 'adds a root goal' do
      result = engine.add_goal(content: 'root goal')
      expect(result[:success]).to be true
      expect(result[:goal][:content]).to eq('root goal')
    end

    it 'assigns a UUID id' do
      result = engine.add_goal(content: 'root')
      expect(result[:goal][:id]).to match(/\A[0-9a-f-]{36}\z/)
    end

    it 'tracks root goal ids' do
      result = engine.add_goal(content: 'root')
      expect(engine.root_goal_ids).to include(result[:goal][:id])
    end

    it 'adds a sub-goal under a parent' do
      parent = engine.add_goal(content: 'parent')
      child = engine.add_goal(content: 'child', parent_id: parent[:goal][:id])
      expect(child[:success]).to be true
      expect(child[:goal][:parent_id]).to eq(parent[:goal][:id])
    end

    it 'does not track sub-goals as root goals' do
      parent = engine.add_goal(content: 'parent')
      child = engine.add_goal(content: 'child', parent_id: parent[:goal][:id])
      expect(engine.root_goal_ids).not_to include(child[:goal][:id])
    end

    it 'fails when parent does not exist' do
      result = engine.add_goal(content: 'orphan', parent_id: 'nonexistent-id')
      expect(result[:success]).to be false
      expect(result[:error]).to include('not found')
    end

    it 'accepts deadline parameter' do
      deadline = Time.now + 3600
      result = engine.add_goal(content: 'goal', deadline: deadline)
      expect(result[:goal][:deadline]).to eq(deadline)
    end
  end

  describe '#decompose' do
    it 'creates sub-goals under a parent' do
      parent = engine.add_goal(content: 'parent')
      result = engine.decompose(goal_id: parent[:goal][:id], sub_goals: [
                                  { content: 'sub1' },
                                  { content: 'sub2' }
                                ])
      expect(result[:success]).to be true
      expect(result[:created].size).to eq(2)
    end

    it 'fails with nonexistent parent' do
      result = engine.decompose(goal_id: 'nonexistent', sub_goals: [{ content: 'x' }])
      expect(result[:success]).to be false
    end

    it 'passes parent domain to sub-goals by default' do
      parent = engine.add_goal(content: 'parent', domain: :coding)
      result = engine.decompose(goal_id: parent[:goal][:id], sub_goals: [{ content: 'sub' }])
      sub_id = result[:created].first[:goal][:id]
      sub = engine.goals[sub_id]
      expect(sub.domain).to eq(:coding)
    end

    it 'allows custom domain on sub-goals' do
      parent = engine.add_goal(content: 'parent', domain: :coding)
      result = engine.decompose(goal_id: parent[:goal][:id], sub_goals: [{ content: 'sub', domain: :ops }])
      sub_id = result[:created].first[:goal][:id]
      sub = engine.goals[sub_id]
      expect(sub.domain).to eq(:ops)
    end
  end

  describe '#activate_goal' do
    it 'activates a proposed goal' do
      id = engine.add_goal(content: 'goal')[:goal][:id]
      result = engine.activate_goal(goal_id: id)
      expect(result[:success]).to be true
      expect(result[:status]).to eq(:active)
    end

    it 'fails with nonexistent goal' do
      result = engine.activate_goal(goal_id: 'nonexistent')
      expect(result[:success]).to be false
    end
  end

  describe '#complete_goal' do
    it 'completes an active goal' do
      id = add_active_goal
      result = engine.complete_goal(goal_id: id)
      expect(result[:success]).to be true
      expect(result[:status]).to eq(:completed)
    end

    it 'fails for a proposed goal' do
      id = engine.add_goal(content: 'goal')[:goal][:id]
      result = engine.complete_goal(goal_id: id)
      expect(result[:success]).to be false
    end
  end

  describe '#abandon_goal' do
    it 'abandons an active goal' do
      id = add_active_goal
      result = engine.abandon_goal(goal_id: id)
      expect(result[:success]).to be true
      expect(result[:status]).to eq(:abandoned)
    end
  end

  describe '#block_goal' do
    it 'blocks an active goal' do
      id = add_active_goal
      result = engine.block_goal(goal_id: id)
      expect(result[:success]).to be true
      expect(result[:status]).to eq(:blocked)
    end

    it 'fails for a proposed goal' do
      id = engine.add_goal(content: 'goal')[:goal][:id]
      result = engine.block_goal(goal_id: id)
      expect(result[:success]).to be false
    end
  end

  describe '#unblock_goal' do
    it 'unblocks a blocked goal' do
      id = add_active_goal
      engine.block_goal(goal_id: id)
      result = engine.unblock_goal(goal_id: id)
      expect(result[:success]).to be true
      expect(result[:status]).to eq(:active)
    end
  end

  describe '#advance_progress' do
    it 'advances goal progress' do
      id = add_active_goal
      result = engine.advance_progress(goal_id: id, amount: 0.4)
      expect(result[:success]).to be true
      expect(result[:progress]).to be_within(0.001).of(0.4)
    end

    it 'propagates average progress to parent' do
      parent_id = engine.add_goal(content: 'parent')[:goal][:id]
      engine.activate_goal(goal_id: parent_id)
      child1 = engine.add_goal(content: 'c1', parent_id: parent_id)[:goal][:id]
      child2 = engine.add_goal(content: 'c2', parent_id: parent_id)[:goal][:id]
      engine.activate_goal(goal_id: child1)
      engine.activate_goal(goal_id: child2)

      engine.advance_progress(goal_id: child1, amount: 0.6)
      engine.advance_progress(goal_id: child2, amount: 0.4)

      parent = engine.goals[parent_id]
      expect(parent.progress).to be_within(0.001).of(0.5)
    end

    it 'fails for nonexistent goal' do
      result = engine.advance_progress(goal_id: 'nonexistent', amount: 0.5)
      expect(result[:success]).to be false
    end
  end

  describe '#detect_conflicts' do
    it 'returns empty conflicts when alone in domain' do
      id = add_active_goal(domain: :unique_domain)
      result = engine.detect_conflicts(goal_id: id)
      expect(result[:success]).to be true
      expect(result[:count]).to eq(0)
    end

    it 'detects conflicts within same domain' do
      id1 = add_active_goal(content: 'goal1', domain: :work, priority: 0.8)
      add_active_goal(content: 'goal2', domain: :work, priority: 0.8)

      result = engine.detect_conflicts(goal_id: id1)
      expect(result[:count]).to be >= 1
    end

    it 'does not conflict across different domains' do
      id1 = add_active_goal(content: 'goal1', domain: :work)
      add_active_goal(content: 'goal2', domain: :personal)

      result = engine.detect_conflicts(goal_id: id1)
      expect(result[:count]).to eq(0)
    end

    it 'returns conflict score and label' do
      id1 = add_active_goal(content: 'goal1', domain: :shared, priority: 0.9)
      add_active_goal(content: 'goal2', domain: :shared, priority: 0.9)
      result = engine.detect_conflicts(goal_id: id1)
      if result[:count] > 0
        conflict = result[:conflicts].first
        expect(conflict).to have_key(:conflict_score)
        expect(conflict).to have_key(:label)
      end
    end

    it 'fails for nonexistent goal' do
      result = engine.detect_conflicts(goal_id: 'nonexistent')
      expect(result[:success]).to be false
    end
  end

  describe '#active_goals' do
    it 'returns only active goals' do
      add_active_goal(content: 'active')
      engine.add_goal(content: 'proposed only')
      expect(engine.active_goals.size).to eq(1)
    end
  end

  describe '#blocked_goals' do
    it 'returns only blocked goals' do
      id = add_active_goal
      engine.block_goal(goal_id: id)
      expect(engine.blocked_goals.size).to eq(1)
    end
  end

  describe '#overdue_goals' do
    it 'returns goals with past deadlines' do
      engine.add_goal(content: 'overdue', deadline: Time.now - 3600)
      expect(engine.overdue_goals.size).to be >= 1
    end

    it 'does not include goals with future deadlines' do
      engine.add_goal(content: 'future', deadline: Time.now + 3600)
      expect(engine.overdue_goals).to be_empty
    end
  end

  describe '#completed_goals' do
    it 'returns only completed goals' do
      id = add_active_goal
      engine.complete_goal(goal_id: id)
      expect(engine.completed_goals.size).to eq(1)
    end
  end

  describe '#goal_tree' do
    it 'returns tree for a root goal' do
      parent_id = engine.add_goal(content: 'root')[:goal][:id]
      engine.add_goal(content: 'child', parent_id: parent_id)
      result = engine.goal_tree(goal_id: parent_id)
      expect(result[:success]).to be true
      expect(result[:tree][:children]).not_to be_empty
    end

    it 'returns children recursively' do
      root_id = engine.add_goal(content: 'root')[:goal][:id]
      child_id = engine.add_goal(content: 'child', parent_id: root_id)[:goal][:id]
      engine.add_goal(content: 'grandchild', parent_id: child_id)
      result = engine.goal_tree(goal_id: root_id)
      expect(result[:tree][:children].first[:children]).not_to be_empty
    end

    it 'fails for nonexistent goal' do
      result = engine.goal_tree(goal_id: 'nonexistent')
      expect(result[:success]).to be false
    end
  end

  describe '#highest_priority' do
    it 'returns goals sorted by priority descending' do
      engine.add_goal(content: 'low', priority: 0.2)
      engine.add_goal(content: 'high', priority: 0.9)
      engine.add_goal(content: 'med', priority: 0.5)

      goals = engine.highest_priority(limit: 3)
      priorities = goals.map(&:priority)
      expect(priorities).to eq(priorities.sort.reverse)
    end

    it 'limits the result count' do
      5.times { |i| engine.add_goal(content: "goal #{i}", priority: rand) }
      goals = engine.highest_priority(limit: 3)
      expect(goals.size).to be <= 3
    end

    it 'excludes completed goals' do
      id = add_active_goal(priority: 1.0)
      engine.complete_goal(goal_id: id)
      goals = engine.highest_priority(limit: 5)
      expect(goals.none? { |g| g.id == id }).to be true
    end
  end

  describe '#decay_all_priorities!' do
    it 'decays inactive goals' do
      engine.add_goal(content: 'proposed', priority: 0.5)
      engine.add_goal(content: 'proposed2', priority: 0.5)
      result = engine.decay_all_priorities!
      expect(result[:decayed]).to be >= 2
    end

    it 'does not decay active goals' do
      id = add_active_goal(priority: 0.5)
      engine.decay_all_priorities!
      goal = engine.goals[id]
      expect(goal.priority).to eq(0.5)
    end
  end

  describe '#reprioritize!' do
    let(:engine) { described_class.new }

    before do
      result = engine.add_goal(content: 'low priority task', domain: :general, priority: 0.3, parent_id: nil,
                               deadline: nil)
      engine.activate_goal(goal_id: result[:goal][:id])
      result = engine.add_goal(content: 'safety monitor degraded', domain: :safety, priority: 0.5, parent_id: nil,
                               deadline: nil)
      engine.activate_goal(goal_id: result[:goal][:id])
    end

    it 'boosts goals matching the signal domain' do
      safety_goal = engine.active_goals.find { |g| g.domain == :safety }
      old_priority = safety_goal.priority
      engine.reprioritize!(signal: { domain: :safety, urgency: :critical })
      expect(safety_goal.priority).to be > old_priority
    end

    it 'does not affect goals in other domains' do
      general_goal = engine.active_goals.find { |g| g.domain == :general }
      old_priority = general_goal.priority
      engine.reprioritize!(signal: { domain: :safety, urgency: :critical })
      expect(general_goal.priority).to eq(old_priority)
    end

    it 'handles unknown domains gracefully' do
      result = engine.reprioritize!(signal: { domain: :unknown, urgency: :low })
      expect(result[:adjusted]).to eq(0)
    end
  end

  describe '#goal_report' do
    it 'reports total goal count' do
      3.times { engine.add_goal(content: 'goal') }
      report = engine.goal_report
      expect(report[:total]).to eq(3)
    end

    it 'includes status breakdown' do
      engine.add_goal(content: 'goal')
      report = engine.goal_report
      expect(report[:statuses]).to have_key(:proposed)
      expect(report[:statuses]).to have_key(:active)
    end

    it 'counts overdue goals' do
      engine.add_goal(content: 'overdue', deadline: Time.now - 3600)
      report = engine.goal_report
      expect(report[:overdue]).to be >= 1
    end

    it 'counts high priority goals' do
      engine.add_goal(content: 'high', priority: 0.8)
      engine.add_goal(content: 'low', priority: 0.3)
      report = engine.goal_report
      expect(report[:high_priority]).to be >= 1
    end
  end

  describe '#to_h' do
    it 'returns complete engine state' do
      engine.add_goal(content: 'goal')
      h = engine.to_h
      expect(h).to have_key(:goals)
      expect(h).to have_key(:root_goal_ids)
      expect(h).to have_key(:report)
    end
  end

  describe 'configured goal behavior' do
    include_context 'with Executive goal settings'

    it 'applies the live priority to new, restored and decomposed goals and preserves explicit values' do
      policy[:default_priority] = 0
      client = Legion::Extensions::Agentic::Executive::GoalManagement::Client.new
      goal = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal
      decomposer = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Decomposer
      expect(client.add_goal(content: 'new')[:goal][:priority]).to eq(0)
      expect(engine.add_goal(content: 'new')[:goal][:priority]).to eq(0)
      expect(goal.new(content: 'new').priority).to eq(0)
      expect(goal.from_h(hash: { content: 'saved' }).priority).to eq(0)
      expect(decomposer.decompose_heuristic({ content: 'review' })).to all(include(priority: 0))
      expect(decomposer.parse_sub_goals('[{"content":"review"}]', :general)).to contain_exactly(include(priority: 0))
      policy[:default_priority] = 0.8
      expect(goal.from_h(hash: { priority: 0 }).priority).to eq(0)
      expect(client.add_goal(content: 'another')[:goal][:priority]).to eq(0.8)
    end

    it 'narrows admission and query limits without evicting saved goals' do
      policy.merge!(max_goals: 2, max_depth: 0, highest_priority_limit: 1)
      parent = engine.add_goal(content: 'parent')[:goal]
      expect(engine.add_goal(content: 'child', parent_id: parent[:id])).to include(success: false, error: 'max tree depth exceeded')
      policy[:max_depth] = 1
      expect(engine.add_goal(content: 'child', parent_id: parent[:id])).to include(success: true)
      expect(engine.add_goal(content: 'another')).to include(success: false, error: 'goal limit reached')
      expect(engine.highest_priority.size).to eq(1)
      policy.merge!(highest_priority_limit: 0, max_goals: 0)
      expect(engine.highest_priority).to be_empty
      expect(engine.goals.size).to eq(2)
      expect(engine.add_goal(content: 'another')).to include(success: false)
    end

    it 'honors zero increments and live changes to urgency and decay' do
      id = add_active_goal(domain: :safety, priority: 0.2)
      goal = engine.goals[id]
      policy.merge!(priority_boost: 0, priority_decay: 0)
      goal.boost_priority!
      goal.decay_priority!
      expect(engine.reprioritize!(signal: { domain: :safety, urgency: :critical })).to include(adjusted: 0)
      expect(goal.priority).to eq(0.2)
      policy.merge!(priority_boost: 0.05, priority_decay: 0.04, urgency_boost: { critical: 0.25 })
      engine.reprioritize!(signal: { domain: :safety, urgency: :critical })
      expect(goal.priority).to eq(0.45)
      goal.decay_priority!
      expect(goal.priority).to eq(0.41)
    end

    it 'updates report labels without changing scores or the underlying lifecycle' do
      first = add_active_goal(priority: 0.5)
      add_active_goal(priority: 0.5)
      goal = engine.goals[first]
      goal.advance_progress!(0.5)
      policy.merge!(priority_thresholds: { high: 0.48 }, progress_thresholds: { nearly_done: 0.49 }, conflict_thresholds: { significant: 0.45 })
      expect(engine.goal_report[:high_priority]).to eq(2)
      expect(goal.to_h).to include(priority_label: :high, progress_label: :nearly_done, progress: 0.5, status: :active)
      expect(engine.detect_conflicts(goal_id: first)[:conflicts].first[:label]).to eq(:significant)
    end
  end
end
