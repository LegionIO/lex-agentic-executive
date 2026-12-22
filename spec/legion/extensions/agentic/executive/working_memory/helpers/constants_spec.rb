# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Agentic::Executive::WorkingMemory::Helpers::Constants do
  let(:defaults) { Legion::Extensions::Agentic::Executive.settings[:working_memory] }

  describe 'capacity' do
    it 'is 4 (Cowan 2001)' do
      expect(defaults[:capacity]).to eq(4)
    end
  end

  describe 'chunk_bonus' do
    it 'is a positive integer' do
      expect(defaults[:chunk_bonus]).to be_a(Integer)
      expect(defaults[:chunk_bonus]).to be > 0
    end
  end

  describe 'BUFFER_TYPES' do
    it 'contains verbal, spatial, and episodic' do
      expect(described_class::BUFFER_TYPES).to contain_exactly(:verbal, :spatial, :episodic)
    end

    it 'is frozen' do
      expect(described_class::BUFFER_TYPES).to be_frozen
    end
  end

  describe 'decay_rate' do
    it 'is a positive float between 0 and 1' do
      expect(defaults[:decay_rate]).to be_a(Float)
      expect(defaults[:decay_rate]).to be_between(0.0, 1.0).exclusive
    end
  end

  describe 'rehearsal_boost' do
    it 'is a positive float between 0 and 1' do
      expect(defaults[:rehearsal_boost]).to be_a(Float)
      expect(defaults[:rehearsal_boost]).to be_between(0.0, 1.0).exclusive
    end
  end

  describe 'priority_levels' do
    it 'has five levels' do
      expect(defaults[:priority_levels].size).to eq(5)
    end

    it 'is ordered from highest to lowest activation' do
      values = defaults[:priority_levels].values
      expect(values).to eq(values.sort.reverse)
    end

    it 'has critical at 1.0' do
      expect(defaults[:priority_levels][:critical]).to eq(1.0)
    end

    it 'keeps configured values separate from the default hash' do
      expect(defaults[:priority_levels]).not_to equal(Legion::Extensions::Agentic::Executive.default_settings[:working_memory][:priority_levels])
    end
  end

  describe 'max_age_ticks' do
    it 'is a positive integer' do
      expect(defaults[:max_age_ticks]).to be_a(Integer)
      expect(defaults[:max_age_ticks]).to be > 0
    end
  end

  describe 'interference_threshold' do
    it 'is a float between 0 and 1' do
      expect(defaults[:interference_threshold]).to be_between(0.0, 1.0)
    end
  end

  describe 'consolidation_threshold' do
    it 'is a float between 0 and 1' do
      expect(defaults[:consolidation_threshold]).to be_between(0.0, 1.0)
    end

    it 'is higher than normal priority activation' do
      expect(defaults[:consolidation_threshold]).to be > defaults[:priority_levels][:normal]
    end
  end

  describe 'load_levels' do
    it 'has five levels' do
      expect(defaults[:load_levels].size).to eq(5)
    end

    it 'is ordered from highest to lowest threshold' do
      values = defaults[:load_levels].values
      expect(values).to eq(values.sort.reverse)
    end

    it 'keeps configured values separate from the default hash' do
      expect(defaults[:load_levels]).not_to equal(Legion::Extensions::Agentic::Executive.default_settings[:working_memory][:load_levels])
    end
  end
end
