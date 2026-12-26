# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Decomposer do
  describe '.decompose' do
    let(:goal_hash) do
      { id: 'goal-001', content: 'fix degraded safety monitor', domain: :safety, priority: 0.7, status: :active }
    end

    context 'with heuristic strategy' do
      it 'returns sub-goals array' do
        result = described_class.decompose(goal: goal_hash, strategy: :heuristic)
        expect(result[:success]).to be true
        expect(result[:sub_goals]).to be_an(Array)
        expect(result[:sub_goals]).not_to be_empty
        expect(result[:sub_goals].first).to have_key(:content)
        expect(result[:sub_goals].first).to have_key(:domain)
      end

      it 'preserves parent domain' do
        result = described_class.decompose(goal: goal_hash, strategy: :heuristic)
        result[:sub_goals].each { |sg| expect(sg[:domain]).to eq(:safety) }
      end

      it 'reports heuristic as strategy_used' do
        result = described_class.decompose(goal: goal_hash, strategy: :heuristic)
        expect(result[:strategy_used]).to eq(:heuristic)
      end
    end

    context 'with model decomposition' do
      it 'falls back to heuristic' do
        hide_const('Legion::LLM')
        expect(described_class.log).not_to receive(:unknown)
        result = described_class.decompose(goal: goal_hash, strategy: :llm)
        expect(result[:success]).to be true
        expect(result[:strategy_used]).to eq(:heuristic)
      end

      it 'keeps the heuristic path when the host has loaded only the optional LLM version' do
        plugin = stub_const('Legion::LLM', Module.new)
        plugin.const_set(:VERSION, '0.1.0')
        expect(described_class.log).not_to receive(:unknown)
        expect(described_class.decompose(goal: goal_hash, strategy: :llm)).to include(strategy_used: :heuristic)
      end

      it 'marks a single chat immediately before dispatch using the complete prompt byte count' do
        goal = goal_hash.merge(content: '検証する', task_id: 17)
        llm = Module.new
        stub_const('Legion::LLM', llm)
        prompt = described_class.build_decomposition_prompt(goal)
        expect(described_class.log).to receive(:unknown).with(
          "action=gaia_llm_call source=lex-agentic-executive operation=decompose api=chat input_bytes=#{prompt.bytesize} goal_id=goal-001 task_id=17"
        ).once.ordered
        expect(llm).to receive(:chat).with(
          message: prompt, tools: [], tool_choice: { mode: :none }, debate: false,
          caller: { extension: 'lex-agentic-executive', operation: 'decompose',
                    requested_by: { identity: 'gaia:executive', type: :service, credential: :internal } }
        ).once.ordered.and_return('[{"content":"verify"}]')

        expect(described_class.decompose(goal: goal, strategy: :llm)).to include(strategy_used: :llm)
      end

      it 'marks the additional ask only when a session actually receives the prompt' do
        llm = Module.new
        stub_const('Legion::LLM', llm)
        session = double('chat session')
        prompt = described_class.build_decomposition_prompt(goal_hash)
        event = 'action=gaia_llm_call source=lex-agentic-executive operation=decompose'
        expect(described_class.log).to receive(:unknown).with("#{event} api=chat input_bytes=#{prompt.bytesize} goal_id=goal-001").once.ordered
        expect(llm).to receive(:chat).once.ordered.and_return(session)
        expect(described_class.log).to receive(:unknown).with("#{event} api=ask input_bytes=#{prompt.bytesize} goal_id=goal-001").once.ordered
        expect(session).to receive(:ask).with(prompt).once.ordered.and_return('[{"content":"verify"}]')

        expect(described_class.decompose(goal: goal_hash, strategy: :llm)).to include(strategy_used: :llm)
      end

      it 'does not mark heuristic work when a provider is loaded' do
        llm = Module.new
        stub_const('Legion::LLM', llm)
        expect(llm).not_to receive(:chat)
        expect(described_class.log).not_to receive(:unknown)

        expect(described_class.decompose(goal: goal_hash)).to include(strategy_used: :heuristic)
      end

      it 'consumes a completed canonical response directly and rejects partial replies or unresolved tool calls' do
        llm = stub_const('Legion::LLM', Module.new)
        type = stub_const('Legion::LLM::Inference::Response', Data.define(:message, :tools, :stop))
        response = type.new(message: { role: :assistant, content: '[{"content":"Use the measured queue history"}]' },
                            tools: [], stop: { reason: :end_turn })
        expect(llm).to receive(:chat).exactly(3).times.and_return(
          response, response.with(stop: { reason: :max_tokens }), response.with(tools: [:outstanding])
        )
        expect(described_class.decompose(goal: goal_hash, strategy: :llm)).to include(
          strategy_used: :llm, sub_goals: [hash_including(content: 'Use the measured queue history')]
        )
        2.times { expect(described_class.decompose(goal: goal_hash, strategy: :llm)).to include(strategy_used: :heuristic) }
      end

      it 'never asks a legacy chat session a second time if the session returns itself' do
        llm = stub_const('Legion::LLM', Module.new)
        session = double('legacy chat session')
        expect(llm).to receive(:chat).once.and_return(session)
        expect(session).to receive(:ask).once.and_return(session)
        expect(described_class.decompose(goal: goal_hash, strategy: :llm)).to include(strategy_used: :heuristic)
      end

      it 'parses native hash responses from Legion::LLM.chat' do
        llm = Module.new
        llm.define_singleton_method(:chat) do |message:, **|
          raise 'missing prompt' if message.to_s.empty?

          { content: '[{"content":"inspect controls","domain":"safety","priority":0.8}]' }
        end
        stub_const('Legion::LLM', llm)

        result = described_class.decompose(goal: goal_hash, strategy: :llm)

        expect(result[:strategy_used]).to eq(:llm)
        expect(result[:sub_goals].first[:content]).to eq('inspect controls')
      end
    end

    context 'with default strategy' do
      it 'uses heuristic when strategy is omitted' do
        result = described_class.decompose(goal: goal_hash)
        expect(result[:success]).to be true
        expect(result[:strategy_used]).to eq(:heuristic)
      end
    end
  end

  describe '.decompose_heuristic' do
    context 'with a known domain' do
      it 'uses the safety domain template' do
        goal = { content: 'monitor failure', domain: :safety, priority: 0.8 }
        steps = described_class.decompose_heuristic(goal)
        expect(steps.size).to eq(3)
        expect(steps.map { |s| s[:content] }).to all(be_a(String))
      end

      it 'uses the cognition domain template' do
        goal = { content: 'knowledge gap', domain: :cognition, priority: 0.6 }
        steps = described_class.decompose_heuristic(goal)
        expect(steps.size).to eq(3)
      end

      it 'uses the perception domain template' do
        goal = { content: 'sensor drift', domain: :perception, priority: 0.5 }
        steps = described_class.decompose_heuristic(goal)
        expect(steps.size).to eq(3)
      end
    end

    context 'with an unknown domain' do
      it 'falls back to default four-step template' do
        goal = { content: 'unknown task', domain: :general, priority: 0.5 }
        steps = described_class.decompose_heuristic(goal)
        expect(steps.size).to eq(4)
      end
    end

    it 'sets priority from parent goal' do
      goal = { content: 'some task', domain: :safety, priority: 0.9 }
      steps = described_class.decompose_heuristic(goal)
      steps.each { |s| expect(s[:priority]).to eq(0.9) }
    end

    it 'defaults priority to 0.5 when not provided' do
      goal = { content: 'some task', domain: :general }
      steps = described_class.decompose_heuristic(goal)
      steps.each { |s| expect(s[:priority]).to eq(0.5) }
    end
  end

  describe '.decompose_by_domain' do
    it 'returns nil for unknown domain' do
      result = described_class.decompose_by_domain('content', :unknown)
      expect(result).to be_nil
    end

    it 'returns array of strings for known domain' do
      result = described_class.decompose_by_domain('test content', :safety)
      expect(result).to be_an(Array)
      expect(result).to all(be_a(String))
    end
  end

  describe '.default_steps' do
    it 'returns four steps' do
      steps = described_class.default_steps('do something')
      expect(steps.size).to eq(4)
    end

    it 'interpolates content into each step' do
      steps = described_class.default_steps('repair the system')
      expect(steps).to all(include('repair the system'))
    end
  end

  describe '.parse_sub_goals' do
    it 'parses valid JSON array' do
      json = '[{"content":"step one","domain":"safety","priority":0.8}]'
      result = described_class.parse_sub_goals(json, :safety)
      expect(result).to be_an(Array)
      expect(result.first[:content]).to eq('step one')
      expect(result.first[:domain]).to eq(:safety)
      expect(result.first[:priority]).to eq(0.8)
    end

    it 'rejects the entire malformed batch instead of accepting a partial decomposition' do
      ['[{"content":"first"},{"domain":[]}]', '[{"priority":{}}]', '[42]'].each do |input|
        expect(described_class.parse_sub_goals(input, :general)).to be_nil
      end
    end

    it 'returns nil for invalid JSON' do
      expect(described_class).to receive(:handle_exception).with(an_instance_of(Legion::JSON::ParseError), level: :warn, operation: :parse_sub_goals)
      expect(described_class.parse_sub_goals('not json', :general)).to be_nil
    end

    it 'returns nil for empty array' do
      expect(described_class.parse_sub_goals('[]', :general)).to be_nil
    end

    it 'strips markdown code fences' do
      json = "```json\n[{\"content\":\"step\",\"domain\":\"general\",\"priority\":0.5}]\n```"
      result = described_class.parse_sub_goals(json, :general)
      expect(result).not_to be_nil
      expect(result.first[:content]).to eq('step')
    end

    it 'clamps priority to 0.0..1.0' do
      json = '[{"content":"x","priority":2.5}]'
      result = described_class.parse_sub_goals(json, :general)
      expect(result.first[:priority]).to eq(1.0)
    end

    it 'uses fallback domain when sub-goal omits domain' do
      json = '[{"content":"x"}]'
      result = described_class.parse_sub_goals(json, :cognition)
      expect(result.first[:domain]).to eq(:cognition)
    end
  end
end
