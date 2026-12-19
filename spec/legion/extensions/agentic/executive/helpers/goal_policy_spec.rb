# frozen_string_literal: true

require 'legion/extensions/agentic/executive/helpers/goal_policy'

RSpec.describe Legion::Extensions::Agentic::Executive::Helpers::GoalPolicy do
  include_context 'with Executive goal settings'

  it 'reads partial overrides under the gem namespace without changing caller settings or defaults' do
    policy[:base_priority] = { inquiry: 0.80 }.freeze
    policy[:stop_words] = %w[PRŰEBA].freeze
    selected = described_class.current
    expect(described_class.settings).to equal(Legion::Settings[:extensions][:agentic][:executive])
    expect(selected[:base_priority]).to include(inquiry: 0.80, prevention: 0.65)
    expect(selected[:stop_words]).to include('prueba', 'the')
    expect(policy[:base_priority]).to eq(inquiry: 0.80)
    expect(policy[:stop_words]).to eq(%w[PRŰEBA])
    expect(Legion::Extensions::Agentic::Executive.default_settings[:goal_management][:base_priority][:inquiry]).to eq(0.55)
  end

  it 'rejects invalid scores and policy bounds without changing them into defaults' do
    [nil, 2, { base_priority: nil }, { base_priority: { rest: 0.5 } }, { base_priority: { skill_gap: Float::NAN } },
     { min_support: 1 }, { min_support: 9 }, { support_boost: Float::INFINITY }, { explicit_priority: -1 },
     { min_inferred_confidence: 0.5 }, { min_explicit_confidence: 1.1 }, { min_inferred_evidence: 1 },
     { max_waiting: 17 }, { candidate_limit: 33 }, { attempt_limit: 13 }, { attempt_limit: 2 }, { retry_seconds: 0 },
     { stop_words: nil }, { stop_words: [''] }, { stop_words: ['x' * 65] }, { stop_words: [12] }].each do |invalid|
      described_class.settings[:goal_management] = invalid
      expect { described_class.current }.to raise_error(ArgumentError, /goal_management/)
    end
  end

  it 'keeps the record and delivery ceilings intact when the operator narrows a single field' do
    policy[:prompt] = { item_bytes: 80 }.freeze
    limits = described_class.current[:prompt]
    expect(limits).to include(title_characters: 55, body_bytes: 76, max_preferences: 6)
    expect(limits).to be_frozen
    expect(policy[:prompt]).to eq(item_bytes: 80)
    expect(Legion::Extensions::Agentic::Executive::PROMPT_CEILINGS).to include(item_bytes: 4096, body_bytes: 3500)
  end

  it 'rejects unreachable support requirements, malformed limits and budgets over the fixed format' do
    invalid = [{ max_open: 17 }, { max_closed: 0 }, { max_evidence: 9 }, { min_support: 4, max_evidence: 3 }, { prompt: 1 }]
    invalid += [{ max_preferences: 7 }, { title_characters: 2 }, { body_bytes: 23 }, { item_bytes: 4097 },
                { item_bytes: 27 }, { list_items: 5 }, { detail_characters: 7 }, { list_item_characters: 241 },
                { body_bytes: '500' }, { unrecognized: 1 }].map { |row| { prompt: row } }
    invalid.each do |override|
      described_class.settings[:goal_management] = override
      expect { described_class.current }.to raise_error(ArgumentError, /goal_management/)
    end
  end
end
