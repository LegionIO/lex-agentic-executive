# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Executive::Volition::Helpers::IntentionStack do
  subject(:stack) { described_class.new }

  def make_intention(drive: :curiosity, domain: :general, goal: 'test', salience: 0.5, **)
    Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
      drive: drive, domain: domain, goal: goal, salience: salience
    )
  end

  describe '#push!' do
    it 'adds an intention' do
      expect(stack.push!(intention: make_intention)).to eq(:pushed)
      expect(stack.size).to eq(1)
    end

    it 'rejects duplicates' do
      stack.push!(intention: make_intention(goal: 'same goal'))
      expect(stack.push!(intention: make_intention(goal: 'same goal'))).to eq(:duplicate)
    end

    it 'rejects when at capacity' do
      Legion::Extensions::Agentic::Executive.settings[:volition][:max_intentions].times do |i|
        stack.push!(intention: make_intention(goal: "goal #{i}"))
      end
      expect(stack.push!(intention: make_intention(goal: 'overflow'))).to eq(:capacity_full)
    end

    it 'reclaims completed history at capacity without losing pending commitments' do
      limit = Legion::Extensions::Agentic::Executive.settings[:volition][:max_intentions]
      intentions = Array.new(limit) { |i| make_intention(goal: "goal #{i}") }
      intentions.each { |intention| stack.push!(intention: intention) }
      stack.complete!(intention_id: intentions.first[:intention_id])
      stack.suspend!(intention_id: intentions.last[:intention_id])
      replacement = make_intention(goal: 'next commitment')

      expect(stack.push!(intention: replacement)).to eq(:pushed)
      expect(stack.size).to eq(limit)
      expect(stack.active.map { |intention| intention[:goal] })
        .to contain_exactly(*intentions[1...-1].map { |intention| intention[:goal] }, 'next commitment')
      expect(stack.resume!(intention_id: intentions.last[:intention_id])).to eq(:resumed)
      expect(stack.push!(intention: make_intention(goal: 'overflow'))).to eq(:capacity_full)
    end

    it 'sorts by salience descending' do
      stack.push!(intention: make_intention(goal: 'low', salience: 0.3))
      stack.push!(intention: make_intention(goal: 'high', salience: 0.9))
      expect(stack.top[:goal]).to eq('high')
    end
  end

  describe '#active' do
    it 'returns only active intentions' do
      stack.push!(intention: make_intention(goal: 'active', salience: 0.5))
      stack.push!(intention: make_intention(goal: 'completed', salience: 0.8))
      stack.complete!(intention_id: stack.top[:intention_id])
      expect(stack.active.size).to eq(1)
    end
  end

  describe '#top' do
    it 'returns highest-salience active intention' do
      stack.push!(intention: make_intention(goal: 'low', salience: 0.3))
      stack.push!(intention: make_intention(goal: 'high', salience: 0.9))
      expect(stack.top[:goal]).to eq('high')
    end

    it 'returns nil when empty' do
      expect(stack.top).to be_nil
    end
  end

  describe '#by_drive' do
    it 'filters by drive type' do
      stack.push!(intention: make_intention(drive: :curiosity, goal: 'c1'))
      stack.push!(intention: make_intention(drive: :urgency, goal: 'u1'))
      expect(stack.by_drive(:curiosity).size).to eq(1)
    end
  end

  describe '#complete!' do
    it 'marks an intention as completed' do
      stack.push!(intention: make_intention(goal: 'task'))
      id = stack.top[:intention_id]
      expect(stack.complete!(intention_id: id)).to eq(:completed)
      expect(stack.active).to be_empty
    end

    it 'returns :not_found for unknown id' do
      expect(stack.complete!(intention_id: 'nonexistent')).to eq(:not_found)
    end
  end

  describe '#suspend! and #resume!' do
    it 'suspends and resumes' do
      stack.push!(intention: make_intention(goal: 'task'))
      id = stack.top[:intention_id]

      expect(stack.suspend!(intention_id: id)).to eq(:suspended)
      expect(stack.active).to be_empty

      expect(stack.resume!(intention_id: id)).to eq(:resumed)
      expect(stack.active.size).to eq(1)
    end
  end

  describe '#decay_all' do
    it 'decays active intentions and expires low-salience ones' do
      stack.push!(intention: make_intention(goal: 'fading', salience: 0.12))
      # First decay: 0.12 - 0.05 = 0.07 < floor(0.1), so expires immediately
      expired = stack.decay_all
      expect(expired).to be >= 1
      expect(stack.active_count).to eq(0)
    end

    it 'preserves high-salience intentions through decay' do
      stack.push!(intention: make_intention(goal: 'strong', salience: 0.8))
      stack.decay_all
      expect(stack.active_count).to eq(1)
      expect(stack.top[:salience]).to be < 0.8
    end
  end

  describe '#reinforce' do
    it 'increases intention salience' do
      stack.push!(intention: make_intention(goal: 'task', salience: 0.5))
      id = stack.top[:intention_id]
      stack.reinforce(id, amount: 0.2)
      expect(stack.find(id)[:salience]).to eq(0.7)
    end
  end

  describe '#stats' do
    it 'returns comprehensive stats' do
      stack.push!(intention: make_intention(drive: :curiosity, goal: 'c1', salience: 0.8))
      stack.push!(intention: make_intention(drive: :urgency, goal: 'u1', salience: 0.6))
      stats = stack.stats
      expect(stats[:total]).to eq(2)
      expect(stats[:active]).to eq(2)
      expect(stats[:by_drive][:curiosity]).to eq(1)
      expect(stats[:top_intention][:goal]).to eq('c1')
    end
  end

  describe 'live intention limits' do
    it 'respects zero capacity and only reclaims completed entries when a replacement fits' do
      items = Array.new(3) { |i| make_intention(goal: "goal #{i}") }
      items.each { |intention| stack.push!(intention: intention) }
      stack.complete!(intention_id: items.first[:intention_id])
      stack.suspend!(intention_id: items.last[:intention_id])
      replacement = make_intention(goal: 'new')
      [0, 2].each do |limit|
        Legion::Settings.with_overlay(extensions: { agentic: { executive: { volition: { max_intentions: limit } } } }) do
          expect(stack.push!(intention: replacement)).to eq(:capacity_full)
          expect(stack.size).to eq(3)
        end
      end
      Legion::Settings.with_overlay(extensions: { agentic: { executive: { volition: { max_intentions: 3 } } } }) do
        expect(stack.push!(intention: replacement)).to eq(:pushed)
        expect(stack.intentions).to contain_exactly(items[1], items[2], replacement)
      end
      expect(stack.push!(intention: make_intention(goal: 'again'))).to eq(:pushed)
    end

    it 'uses the current floor, decay, lifetime and reinforcement for existing intentions' do
      item = make_intention(salience: 0.4)
      stack.push!(intention: item)
      limits = { intention_floor: 0, intention_decay: 0, max_intention_age: 2, reinforcement: 0.3 }
      Legion::Settings.with_overlay(extensions: { agentic: { executive: { volition: limits } } }) do
        expect(stack.decay_all).to eq(0)
        expect(item[:salience]).to eq(0.4)
        stack.reinforce(item[:intention_id])
        expect(item[:salience]).to eq(0.7)
        expect(stack.decay_all).to eq(1)
        expect(stack.size).to eq(0)
      end
      stack.push!(intention: make_intention(goal: 'other', salience: 0.4))
      Legion::Settings.with_overlay(extensions: { agentic: { executive: { volition: { intention_floor: 0.5 } } } }) do
        expect(stack.decay_all).to eq(1)
        expect(stack.size).to eq(0)
      end
    end
  end
end
