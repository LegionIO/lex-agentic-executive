# frozen_string_literal: true

require 'open3'
require 'tempfile'
require 'legion/extensions/agentic/executive/settings'

RSpec.describe Legion::Extensions::Agentic::Executive, '.settings' do
  include_context 'with Executive goal settings'

  def review(**)
    Legion::Extensions::Agentic::Executive::GoalManagement.deliberate(agent_id: 'reader', identity: 'one')
  end

  it 'reads partial overrides under the gem namespace without changing caller settings or defaults' do
    policy[:base_priority] = { inquiry: 0.80 }.freeze
    policy[:stop_words] = %w[PRŰEBA].freeze
    selected = described_class.settings[:goal_management]
    expect(described_class.settings).to eq(Legion::Settings[:extensions][:agentic][:executive])
    expect(selected[:base_priority]).to include(inquiry: 0.80, prevention: 0.65)
    expect(selected[:stop_words]).to include('PRŰEBA', 'the')
    expect(review[:goals]).to be_empty
    expect(policy[:base_priority]).to eq(inquiry: 0.80)
    expect(policy[:stop_words]).to eq(%w[PRŰEBA])
    expect(Legion::Extensions::Agentic::Executive.default_settings[:goal_management][:base_priority][:inquiry]).to eq(0.55)
  end

  it 'rejects invalid scores and policy bounds without changing them into defaults' do
    [nil, 2, { base_priority: nil }, { base_priority: { rest: 0.5 } }, { base_priority: { skill_gap: Float::NAN } },
     { min_support: 1 }, { min_support: 9 }, { support_boost: Float::INFINITY }, { explicit_priority: -1 },
     { min_inferred_confidence: 0.5 }, { min_explicit_confidence: 1.1 }, { min_inferred_evidence: 1 },
     { max_prior_grades: -1 }, { max_prior_grades: 17 }, { max_waiting: 17 }, { candidate_limit: 33 },
     { attempt_limit: 13 }, { attempt_limit: 2 }, { retry_seconds: 0 },
     { stop_words: nil }, { stop_words: [''] }, { stop_words: ['x' * 65] }, { stop_words: [12] }].each do |invalid|
      Legion::Settings.with_overlay(extensions: { agentic: { executive: { goal_management: invalid } } }) do
        expect { review }.to raise_error(ArgumentError, /goal_management/)
      end
    end
  end

  it 'keeps the record and delivery ceilings intact when the operator narrows a single field' do
    policy[:prompt] = { item_bytes: 80 }.freeze
    prompt = described_class.settings[:goal_management][:prompt]
    expect(prompt).to include(title_characters: 160, body_bytes: 3500, max_preferences: 6)
    request = Legion::Extensions::Agentic::Executive::GoalManagement.pursuit_request(
      step: { stage: 'work', need: { kind: 'need', topic: 'summary', value: 'Summarize local notes.' }, approach: 'draft',
              plan: { objective: 'Organize notes', benefit: 'Recall notes', steps: ['Read notes'], criteria: ['All notes covered'] } }
    )
    expect(request[:schema][:properties]).to include(title: include(maxLength: 55), body: include(maxLength: 76))
    expect(request[:system]).to include('55 characters', '76 UTF-8 bytes')
    expect(described_class.settings[:goal_management][:prompt]).to eq(prompt)
    expect(policy[:prompt]).to eq(item_bytes: 80)
    expect(Legion::Extensions::Agentic::Executive::PROMPT_CEILINGS).to include(item_bytes: 4096, body_bytes: 3500)
  end

  it 'rejects unreachable support requirements, malformed limits and budgets over the fixed format' do
    invalid = [{ max_open: 17 }, { max_closed: 0 }, { max_evidence: 9 }, { min_support: 4, max_evidence: 3 }, { prompt: 1 }]
    invalid += [{ max_preferences: 7 }, { title_characters: 2 }, { body_bytes: 23 }, { item_bytes: 4097 },
                { item_bytes: 27 }, { list_items: 5 }, { detail_characters: 7 }, { list_item_characters: 241 },
                { body_bytes: '500' }, { unrecognized: 1 }].map { |row| { prompt: row } }
    invalid.each do |override|
      policy.replace(override)
      expect { review }.to raise_error(ArgumentError, /goal_management/)
    end
  end

  it 'keeps profile overlays isolated across concurrent decisions and preserves zero' do
    workers = [0, 0.4].map do |score|
      Thread.new do
        profile = { goal_management: { explicit_priority: score } }
        Legion::Settings.with_overlay(extensions: { agentic: { executive: profile, learning: { goal_management: { explicit_priority: 1 } } } }) do
          signal = { id: 'request', source: 'human', kind: 'preference', domain: 'review', focus: 'coverage' }
          decision = Legion::Extensions::Agentic::Executive::GoalManagement.deliberate(agent_id: 'reader', identity: 'one', signals: [signal])
          decision[:selected][:priority]
        end
      end
    end
    expect(workers.map(&:value)).to eq([0, 0.4])
    expect(described_class.settings[:goal_management][:explicit_priority]).to eq(0.95)
  end

  it 'loads partial standalone settings and replays defaults and sibling settings on reload' do
    script = <<~RUBY
      require 'legion/settings'
      require 'tempfile'
      Tempfile.create(['goals', '.json']) do |file|
        write = lambda do |limit|
          goals = { min_support: limit, prompt: { max_preferences: 0 } }
          executive = { goal_management: goals, volition: { drive_weights: { curiosity: 0 } }, working_memory: { capacity: limit } }
          branches = { executive: executive, other: { enabled: false } }
          File.write(file.path, Legion::JSON.dump({ extensions: { agentic: branches } }))
        end
        write.call(3)
        Legion::Settings.load(config_file: file.path)
        require 'legion/extensions/agentic/executive/goal_management/initiative'
        tools = Legion::Extensions::Agentic::Executive::GoalManagement::Research.available_tools
        abort 'standalone research unavailable' unless tools.include?(Legion::Extensions::Agentic::Executive::KNOWLEDGE_RETRIEVE)
        require 'legion/extensions/agentic/executive/goal_management'
        require 'legion/extensions/agentic/executive'
        memory = Legion::Extensions::Agentic::Executive::WorkingMemory::Client.new
        [3, 4].each do |limit|
          if limit == 4
            write.call(limit)
            Legion::Settings.reload!
          end
          values = Legion::Extensions::Agentic::Executive.settings[:goal_management]
          abort 'stale buffer capacity' unless memory.working_memory_stats[:capacity] == limit
          drives = Legion::Extensions::Agentic::Executive.settings[:volition][:drive_weights]
          abort 'incorrect nested drive values' unless drives.values_at(:curiosity, :urgency) == [0, 0.2]
          abort 'wrong support threshold' unless values[:min_support] == limit
          abort 'incomplete prompt limits' unless values[:prompt].values_at(:max_preferences, :body_bytes) == [0, 3500]
          abort 'sibling changed' unless Legion::Settings[:extensions][:agentic][:other][:enabled] == false
          abort 'missing defaults' unless values[:base_priority][:inquiry] == 0.55
          signals = 3.times.map { |id| { id: id, source: 'human', kind: 'question', domain: 'review', focus: 'coverage' } }
          result = Legion::Extensions::Agentic::Executive::GoalManagement.deliberate(agent_id: 'reader', identity: 'one', signals: signals)
          abort 'stale settings' unless result[:selected].nil? == (limit == 4)
        end
        abort 'host required' unless memory.working_memory_stats[:success]
      end
    RUBY
    _output, error, status = Open3.capture3({ 'LEGION_DNS_BOOTSTRAP' => 'false' }, RbConfig.ruby, '-Ilib', '-e', script)
    expect(status).to be_success, error
  end
end
