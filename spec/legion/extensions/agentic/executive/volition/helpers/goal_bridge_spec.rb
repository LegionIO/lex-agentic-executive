# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/client'
require 'legion/extensions/agentic/executive/volition/helpers/goal_bridge'
require 'timeout'

RSpec.describe Legion::Extensions::Agentic::Executive::Volition::Helpers::GoalBridge do
  let(:goal_client) { Legion::Extensions::Agentic::Executive::GoalManagement::Client.new }
  let(:bridge) { described_class.new(goal_client: goal_client) }

  describe '#bridge_intentions' do
    let(:intentions) do
      [
        { intention_id: 'int-001', drive: :curiosity, domain: :cognition,
          goal: 'explore knowledge gap in perception', salience: 0.8,
          state: :active, context: {} },
        { intention_id: 'int-002', drive: :corrective, domain: :safety,
          goal: 'fix degraded safety monitor', salience: 0.6,
          state: :active, context: {} }
      ]
    end

    it 'creates a goal for each active intention' do
      result = bridge.bridge_intentions(intentions)
      expect(result[:bridged]).to eq(2)
      expect(result[:goal_ids].size).to eq(2)
      expect(goal_client.list_active_goals[:goals]).to be_empty
      proposed = goal_client.goal_status[:statuses][:proposed]
      expect(proposed).to eq(2)
    end

    it 'maps salience to goal priority' do
      result = bridge.bridge_intentions(intentions)
      goals = result[:goal_ids].map { |id| goal_client.get_goal_tree(goal_id: id) }
      priorities = goals.map { |g| g[:tree][:priority] }
      expect(priorities.first).to be > priorities.last
    end

    it 'skips non-active intentions' do
      intentions[1][:state] = :suspended
      result = bridge.bridge_intentions(intentions)
      expect(result[:bridged]).to eq(1)
      expect(result[:skipped]).to eq(1)
    end

    it 'skips duplicate intentions already bridged' do
      bridge.bridge_intentions(intentions)
      result = bridge.bridge_intentions(intentions)
      expect(result[:bridged]).to eq(0)
      expect(result[:duplicates]).to eq(2)
    end

    it 'returns empty result for empty input' do
      result = bridge.bridge_intentions([])
      expect(result[:bridged]).to eq(0)
      expect(result[:goal_ids]).to be_empty
    end

    it 'creates unrelated goals concurrently without holding the owner mutex or duplicating the same intention' do
      entered = Queue.new
      release = Queue.new
      owner_mutex = bridge.instance_variable_get(:@mutex)
      calls = Queue.new
      allow(goal_client).to receive(:add_goal).and_wrap_original do |original, **arguments|
        calls << arguments[:content]
        if arguments[:content] == intentions.first[:goal]
          entered << true
          release.pop
        end
        expect(owner_mutex.owned?).to be(false)
        original.call(**arguments)
      end
      persistence = bridge.instance_variable_get(:@persistence)
      allow(persistence).to receive(:save_bridge_state).and_wrap_original do |original, snapshot, &accepted|
        expect(owner_mutex.owned?).to be(false)
        original.call(snapshot, &accepted)
      end

      first = Thread.new { bridge.bridge_intentions([intentions.first]) }
      Timeout.timeout(5) { entered.pop }
      duplicate = Thread.new { bridge.bridge_intentions([intentions.first]) }
      other = Thread.new { bridge.bridge_intentions([intentions.last]) }
      expect(other.join(5)).to equal(other)
      expect(other.value).to include(bridged: 1)
      release << true
      expect(first.join(5)).to equal(first)
      expect(duplicate.join(5)).to equal(duplicate)
      expect(first.value).to include(bridged: 1)
      expect(duplicate.value).to include(bridged: 0, duplicates: 1)
      expect(calls.size).to eq(2)
      expect(goal_client.goal_status[:total]).to eq(2)
    ensure
      release << true if release
      [first, duplicate, other].compact.each { |thread| thread.kill unless thread.join(5) }
    end

    it 'preserves original creation failures and recursive errors while allowing a later retry' do
      failure = IOError.new('synthetic creation failure')
      attempt = 0
      allow(goal_client).to receive(:add_goal).and_wrap_original do |original, **arguments|
        attempt += 1
        raise failure if attempt == 1

        bridge.bridge_intentions([intentions.first]) if attempt == 2
        original.call(**arguments)
      end

      expect { bridge.bridge_intentions([intentions.first]) }.to(raise_error { |error| expect(error).to equal(failure) })
      expect { bridge.bridge_intentions([intentions.first]) }.to raise_error(ThreadError)
      expect(bridge.bridge_intentions([intentions.first])).to include(bridged: 1)
      expect(bridge.bridge_intentions([intentions.first])).to include(bridged: 0, duplicates: 1)
      expect(goal_client.goal_status[:total]).to eq(1)
    end

    it 'does not overwrite a newer completed bridge snapshot after an interleaved real cache write' do
      previous = ENV.fetch('LEGION_MODE', nil)
      ENV['LEGION_MODE'] = 'lite'
      Legion::Cache.setup
      raise 'Expected isolated in-memory cache' unless Legion::Cache.using_memory?

      persistence = bridge.instance_variable_get(:@persistence)
      interleaved = false
      dispositions = []
      allow(persistence).to receive(:save_bridge_state).and_wrap_original do |original, snapshot, &accepted|
        original.call(snapshot, &accepted).tap { |saved| dispositions << saved }
      end
      allow(persistence).to receive(:cache_cas).and_wrap_original do |original, key, **options, &accepted|
        if key.end_with?(':bridge') && !interleaved
          interleaved = true
          expect(bridge.bridge_intentions([intentions.last])).to include(bridged: 1)
        end
        original.call(key, **options, &accepted)
      end

      expect(bridge.bridge_intentions([intentions.first])).to include(bridged: 1)
      expect(dispositions).to eq([true, false])
      expect(persistence.load_bridge_state.size).to eq(2)
      expect(goal_client.goal_status[:total]).to eq(2)
    ensure
      Legion::Cache.shutdown
      ENV['LEGION_MODE'] = previous
    end
  end
end
