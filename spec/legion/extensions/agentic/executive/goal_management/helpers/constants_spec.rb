# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants do
  let(:defaults) { Legion::Extensions::Agentic::Executive.settings[:goal_management] }
  let(:goal) { Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal }
  let(:engine) { Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalEngine.new }

  describe 'goal defaults' do
    it 'max_goals is 500' do
      expect(defaults[:max_goals]).to eq(500)
    end

    it 'max_depth is 10' do
      expect(defaults[:max_depth]).to eq(10)
    end

    it 'default_priority is 0.5' do
      expect(defaults[:default_priority]).to eq(0.5)
    end

    it 'priority_boost is 0.1' do
      expect(defaults[:priority_boost]).to eq(0.1)
    end

    it 'priority_decay is 0.02' do
      expect(defaults[:priority_decay]).to eq(0.02)
    end

    it 'the complete label threshold is 0.9' do
      expect(defaults[:progress_thresholds][:complete]).to eq(0.9)
    end

    it 'the significant conflict threshold is 0.6' do
      expect(defaults[:conflict_thresholds][:significant]).to eq(0.6)
    end
  end

  describe 'GOAL_STATUSES' do
    it 'includes all lifecycle states' do
      expect(described_class::GOAL_STATUSES).to eq(%i[proposed active blocked completed abandoned])
    end

    it 'is frozen' do
      expect(described_class::GOAL_STATUSES).to be_frozen
    end
  end

  describe 'PRIORITY_LABELS' do
    it 'labels critical for high priority' do
      label = goal.new(content: 'sample', priority: 0.9).priority_label
      expect(label).to eq(:critical)
    end

    it 'labels trivial for low priority' do
      label = goal.new(content: 'sample', priority: 0.05).priority_label
      expect(label).to eq(:trivial)
    end

    it 'labels high for 0.7' do
      label = goal.new(content: 'sample', priority: 0.7).priority_label
      expect(label).to eq(:high)
    end

    it 'labels moderate for 0.5' do
      label = goal.new(content: 'sample', priority: 0.5).priority_label
      expect(label).to eq(:moderate)
    end
  end

  describe 'PROGRESS_LABELS' do
    it 'labels complete at 0.95' do
      label = goal.from_h(hash: { progress: 0.95 }).progress_label
      expect(label).to eq(:complete)
    end

    it 'labels not_started at 0.0' do
      label = goal.from_h(hash: { progress: 0.0 }).progress_label
      expect(label).to eq(:not_started)
    end

    it 'labels in_progress at 0.5' do
      label = goal.from_h(hash: { progress: 0.5 }).progress_label
      expect(label).to eq(:in_progress)
    end
  end

  describe 'CONFLICT_LABELS' do
    it 'labels severe at 0.9' do
      first = engine.add_goal(content: 'first', priority: 0.9)[:goal]
      engine.add_goal(content: 'second', priority: 0.9)
      label = engine.detect_conflicts(goal_id: first[:id])[:conflicts].first[:label]
      expect(label).to eq(:severe)
    end

    it 'labels none at 0.05' do
      first = engine.add_goal(content: 'first', priority: 0.05)[:goal]
      engine.add_goal(content: 'second', priority: 0.05)
      label = engine.detect_conflicts(goal_id: first[:id])[:conflicts].first[:label]
      expect(label).to eq(:none)
    end
  end
end
