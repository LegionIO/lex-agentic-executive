# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence do
  let(:persistence) { described_class.new(namespace: 'test_goals') }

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

  it 'uses the native TTL from the gem namespace and reports failed writes' do
    expect(persistence.cache_default_ttl).to eq(86_400)
    Legion::Settings.with_overlay(extensions: { agentic: { executive: { goal_cache_ttl: 20 } } }) do
      expect(persistence.cache_default_ttl).to eq(20)
      expect(persistence.save_goal({ id: 'g-ttl' })).to be_truthy
    end
    expect(persistence.cache_default_ttl).to eq(86_400)
    allow(persistence).to receive(:cache_cas).and_return(false)
    expect(persistence.save_goal({ id: 'g-failed' })).to be(false)
    expect(persistence.load_all.keys).to eq(['g-ttl'])
  end

  it 'rehydrates deadlines and goals through a native in-memory cache' do
    engine = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalEngine.new
    id = engine.add_goal(content: 'example', deadline: Time.now - 30)[:goal][:id]
    restored = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalEngine.new
    expect(restored.overdue_goals.map(&:id)).to eq([id])
    expect(restored.goal_tree(goal_id: id)[:tree]).to include(content: 'example', overdue: true)
  end

  it 'does not reissue an intention after restoring the serialized bridge' do
    client = Legion::Extensions::Agentic::Executive::GoalManagement::Client.new
    bridge = Legion::Extensions::Agentic::Executive::Volition::Helpers::GoalBridge
    intention = { drive: :curiosity, domain: :research, goal: 'review source', salience: 0.6, state: :active }
    expect(bridge.new(goal_client: client).bridge_intentions([intention])).to include(bridged: 1)
    expect(bridge.new(goal_client: client).bridge_intentions([intention])).to include(bridged: 0, duplicates: 1)
  end

  it 'reports the original native parse failure while retaining nil recovery' do
    persistence.cache_set('test_goals:goal:invalid', 'synthetic invalid record')
    failure = nil
    original_backtrace = nil
    allow(persistence).to receive(:json_load).and_wrap_original do |original, raw|
      original.call(raw)
    rescue Legion::JSON::ParseError => e
      failure = e
      original_backtrace = e.backtrace.dup
      raise
    end
    expect(persistence).to receive(:handle_exception) do |error, level:, operation:, **|
      expect(operation).to eq(:load_goal)
      expect(level).to eq(:warn)
      expect(error).to equal(failure)
      expect(error.backtrace).to eq(original_backtrace)
    end
    expect(persistence.load_goal('invalid')).to be_nil
  end

  it 'refuses a malformed-index write through the single existing safe decoder without clearing the bytes' do
    original = 'invalid index bytes'
    persistence.cache_set('test_goals:index', original)
    expect(persistence).to receive(:handle_exception).once.and_call_original
    expect(persistence.save_goal(id: 'new-goal', content: 'new')).to be(false)
    expect(persistence.cache_get('test_goals:index')).to eq(original)
  end

  it 'preserves the recoverable goal and malformed index when deletion cannot safely update that index' do
    persistence.save_goal(id: 'retained', content: 'recoverable')
    original = 'invalid index bytes'
    persistence.cache_set('test_goals:index', original)
    expect(persistence).to receive(:handle_exception).once.and_call_original

    expect(persistence.delete_goal('retained')).to be(false)
    expect(persistence.cache_get('test_goals:index')).to eq(original)
    expect(persistence.load_goal('retained')).to include(content: 'recoverable')
  end

  it 'retains both admissions when another writer changes the index before the atomic update' do
    interleaved = false
    %i[set cas].each do |operation|
      allow(Legion::Cache).to receive(operation).and_wrap_original do |original, key, *args, **kwargs, &block|
        if key.end_with?('test_goals:index') && !interleaved
          interleaved = true
          expect(persistence.save_goal(id: 'second', content: 'second')).to be_truthy
        end
        original.call(key, *args, **kwargs, &block)
      end
    end

    expect(persistence.save_goal(id: 'first', content: 'first')).to be_truthy
    expect(interleaved).to be(true)
    expect(persistence.load_all.keys).to contain_exactly('first', 'second')
  end

  it 'reports an index CAS failure without claiming the goal is durably indexed' do
    allow(persistence).to receive(:cache_cas).and_wrap_original do |original, key, **kwargs, &block|
      key.end_with?(':index') ? false : original.call(key, **kwargs, &block)
    end

    expect(persistence.save_goal(id: 'unindexed', content: 'pending')).to be(false)
    expect(persistence.load_all).to be_empty
  end

  it 'preserves unexpected callback failures without replacing them or committing the goal' do
    failure = IOError.new('unexpected owner failure')
    expect do
      persistence.save_goal(id: 'not-committed') { raise failure }
    end.to(raise_error { |error| expect(error).to equal(failure) })
    expect(persistence.load_goal('not-committed')).to be_nil
  end

  it 'bounds proven nonwrite retries and retains the competing index bytes' do
    attempts = 0
    allow(persistence).to receive(:cache_cas).and_wrap_original do |original, key, **kwargs, &block|
      if key.end_with?(':index')
        attempts += 1
        persistence.cache_set('test_goals:index', persistence.json_dump(["winner-#{attempts}"]))
      end
      original.call(key, **kwargs, &block)
    end

    expect(persistence.save_goal(id: 'contended', content: 'pending')).to be(false)
    expect(attempts).to eq(2)
    expect(persistence.cache_get('test_goals:index')).to eq(persistence.json_dump(['winner-2']))
  end

  it 'decodes and diagnoses only outside native atomic callbacks' do
    inside_callback = false
    allow(Legion::Cache).to receive(:cas).and_wrap_original do |original, *args, **kwargs, &block|
      original.call(*args, **kwargs) do |current|
        inside_callback = true
        begin
          block.call(current)
        ensure
          inside_callback = false
        end
      end
    end
    allow(persistence).to receive(:json_load).and_wrap_original do |original, *args|
      expect(inside_callback).to be(false)
      original.call(*args)
    end
    allow(persistence).to receive(:handle_exception).and_wrap_original do |original, *args, **kwargs|
      expect(inside_callback).to be(false)
      original.call(*args, **kwargs)
    end

    expect(persistence.save_goal(id: 'first')).to be_truthy
    expect(persistence.save_goal(id: 'second')).to be_truthy
    persistence.cache_set('test_goals:index', 'invalid index bytes')
    expect(persistence.save_goal(id: 'third')).to be(false)
  end

  describe '#save_goal / #load_goal' do
    it 'round-trips a goal hash' do
      goal_hash = { id: 'g-001', content: 'test', domain: :safety, priority: 0.7,
                    status: :active, progress: 0.0, sub_goal_ids: [] }
      persistence.save_goal(goal_hash)
      expect(persistence.save_goal(**goal_hash)).to be_truthy
      loaded = persistence.load_goal('g-001')
      expect(loaded[:content]).to eq('test')
      # JSON round-trip: symbol values become strings; Goal.from_h re-symbolizes via to_sym
      expect(loaded[:domain].to_sym).to eq(:safety)
    end

    it 'returns nil for missing goal' do
      expect(persistence.load_goal('nonexistent')).to be_nil
    end

    it 'updates the index on save' do
      persistence.save_goal({ id: 'g-idx', content: 'indexed', domain: :general,
                              priority: 0.5, status: :proposed, progress: 0.0, sub_goal_ids: [] })
      all = persistence.load_all
      expect(all.keys).to include('g-idx')
    end
  end

  describe '#save_all / #load_all' do
    it 'round-trips multiple goals' do
      goals = {
        'g-001' => { id: 'g-001', content: 'goal one', domain: :safety, priority: 0.5,
                     status: :active, progress: 0.0, sub_goal_ids: [] },
        'g-002' => { id: 'g-002', content: 'goal two', domain: :cognition, priority: 0.8,
                     status: :proposed, progress: 0.0, sub_goal_ids: [] }
      }
      persistence.save_all(goals)
      loaded = persistence.load_all
      expect(loaded.size).to eq(2)
      expect(loaded['g-001'][:content]).to eq('goal one')
    end

    it 'returns empty hash when nothing saved' do
      expect(persistence.load_all).to eq({})
    end
  end

  describe '#delete_goal' do
    it 'removes a goal from cache' do
      persistence.save_goal({ id: 'g-del', content: 'delete me', domain: :general,
                              priority: 0.5, status: :active, progress: 0.0, sub_goal_ids: [] })
      persistence.delete_goal('g-del')
      expect(persistence.load_goal('g-del')).to be_nil
    end

    it 'removes the goal id from the index' do
      persistence.save_goal({ id: 'g-rm', content: 'remove from index', domain: :general,
                              priority: 0.5, status: :active, progress: 0.0, sub_goal_ids: [] })
      persistence.delete_goal('g-rm')
      all = persistence.load_all
      expect(all.keys).not_to include('g-rm')
    end
  end

  describe '#save_bridge_state / #load_bridge_state' do
    it 'round-trips bridge tracking hash' do
      # JSON round-trip with symbolize_names: true turns string keys into symbols
      state = { 'curiosity:cognition:explore gaps' => 'g-001' }
      persistence.save_bridge_state(state)
      loaded = persistence.load_bridge_state
      expect(loaded.values.first).to eq('g-001')
    end

    it 'returns empty hash when nothing saved' do
      expect(persistence.load_bridge_state).to eq({})
    end
  end

  describe 'when cache unavailable' do
    before { Legion::Cache.shutdown }

    it 'returns nil on load_goal' do
      expect(persistence.load_goal('g-001')).to be_nil
    end

    it 'returns false on save_goal' do
      expect(persistence.save_goal({ id: 'g-001', content: 'x' })).to be false
    end

    it 'returns empty hash on load_all' do
      expect(persistence.load_all).to eq({})
    end

    it 'returns empty hash on load_bridge_state' do
      expect(persistence.load_bridge_state).to eq({})
    end

    it 'returns false on save_bridge_state' do
      expect(persistence.save_bridge_state({ 'k' => 'v' })).to be false
    end

    it 'returns false on delete_goal' do
      expect(persistence.delete_goal('g-001')).to be false
    end
  end
end
