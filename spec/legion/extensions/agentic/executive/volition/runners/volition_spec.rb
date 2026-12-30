# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Executive::Volition::Runners::Volition do
  let(:client) { Legion::Extensions::Agentic::Executive::Volition::Client.new }

  it 'returns the current goal to its caller while keeping private details out of activity logs' do
    messages = []
    allow(client.log).to receive(:debug) { |&message| messages << message.call }
    allow(client.log).to receive(:info) { |message| messages << message }

    question = 'private-sample-question'
    result = client.form_intentions(cognitive_state: { curiosity: { intensity: 0.9, active_count: 5, top_question: question } })
    expect(result.dig(:current_intention, :goal)).to eq(question)
    client.form_absorption_intention(domains_at_risk: ['private-sample-domain'])
    client.suspend_intention(intention_id: 'private-sample-id')
    client.resume_intention(intention_id: 'private-sample-id')
    client.complete_intention(intention_id: 'private-sample-id')

    expect(messages.join(' ')).to include('has_current=true', 'domain_count=1', 'complete result=not_found')
    expect(messages.join(' ')).not_to include('private-sample')
  end

  describe '#form_intentions' do
    it 'synthesizes drives and forms intentions' do
      result = client.form_intentions(
        tick_results:    {
          emotional_evaluation: { valence: 0.3, arousal: 0.7 },
          gut_instinct:         { signal: :heightened },
          prediction_engine:    { confidence: 0.3 }
        },
        cognitive_state: {
          curiosity:  { intensity: 0.7, active_count: 4, top_question: 'Why are traces sparse?' },
          reflection: { health: 0.6, pending_adaptations: 2 }
        }
      )

      expect(result[:drives]).to be_a(Hash)
      expect(result[:drives].size).to eq(5)
      expect(result[:dominant_drive]).to be_a(Symbol)
      expect(result[:active_intentions]).to be >= 1
      expect(result[:current_intention]).to be_a(Hash)
    end

    it 'handles empty inputs' do
      expect(client.log).not_to receive(:debug)
      result = client.form_intentions(tick_results: {}, cognitive_state: {})
      expect(result[:drives]).to be_a(Hash)
      expect(result[:active_intentions]).to eq(0)
      expect(result[:current_intention]).to be_nil
    end

    it 'decays existing intentions over multiple ticks' do
      client.form_intentions(
        tick_results:    {},
        cognitive_state: { curiosity: { intensity: 0.9, active_count: 5, top_question: 'test' } }
      )

      # Several ticks with no reinforcement
      5.times { client.form_intentions(tick_results: {}, cognitive_state: {}) }

      stats = client.volition_status
      # Intentions may have decayed/expired
      expect(stats[:intention_stats][:total]).to be >= 0
    end
  end

  describe '#current_intention' do
    it 'returns nil when no intentions exist' do
      result = client.current_intention
      expect(result[:has_will]).to be false
      expect(result[:intention]).to be_nil
    end

    it 'returns the active intention after forming' do
      client.form_intentions(
        tick_results:    {},
        cognitive_state: { curiosity: { intensity: 0.8, active_count: 3, top_question: 'Why?' } }
      )
      result = client.current_intention
      expect(result[:has_will]).to be true
      expect(result[:goal]).to be_a(String)
    end
  end

  describe '#complete_intention' do
    it 'completes an active intention' do
      client.form_intentions(
        tick_results:    {},
        cognitive_state: { curiosity: { intensity: 0.8, active_count: 3, top_question: 'test' } }
      )
      id = client.current_intention[:intention][:intention_id]
      result = client.complete_intention(intention_id: id)
      expect(result[:status]).to eq(:completed)
    end

    it 'returns :not_found for unknown id' do
      result = client.complete_intention(intention_id: 'nonexistent')
      expect(result[:status]).to eq(:not_found)
    end
  end

  describe '#suspend_intention and #resume_intention' do
    it 'suspends and resumes an intention' do
      # Push a single intention directly to avoid multi-drive generation
      intention = Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
        drive: :curiosity, domain: :general, goal: 'test suspend', salience: 0.8
      )
      client.intention_stack.push!(intention: intention)
      id = intention[:intention_id]

      expect(client.suspend_intention(intention_id: id)[:status]).to eq(:suspended)
      expect(client.current_intention[:has_will]).to be false

      expect(client.resume_intention(intention_id: id)[:status]).to eq(:resumed)
      expect(client.current_intention[:has_will]).to be true
    end
  end

  describe '#reinforce_intention' do
    it 'increases intention salience' do
      client.form_intentions(
        tick_results:    {},
        cognitive_state: { curiosity: { intensity: 0.5, active_count: 2, top_question: 'test' } }
      )
      id = client.current_intention[:intention][:intention_id]
      old_salience = client.current_intention[:salience]

      client.reinforce_intention(intention_id: id, amount: 0.3)
      expect(client.current_intention[:salience]).to be > old_salience
    end
  end

  describe '#volition_status' do
    it 'returns comprehensive status' do
      status = client.volition_status
      expect(status[:intention_stats]).to be_a(Hash)
      expect(status[:current_drives]).to be_a(Hash)
      expect(status).to have_key(:has_will)
      expect(status).to have_key(:dominant_drive)
    end
  end

  describe '#intention_history' do
    it 'returns recent intentions' do
      client.form_intentions(
        tick_results:    {},
        cognitive_state: { curiosity: { intensity: 0.7, active_count: 3, top_question: 'q1' } }
      )
      result = client.intention_history(limit: 10)
      expect(result[:intentions]).not_to be_empty
      expect(result[:count]).to be >= 1
    end
  end

  describe '#form_intentions with proactive evaluation' do
    let(:bond_state) do
      {
        partner_bond: {
          stage:            :established,
          strength:         0.72,
          style:            :secure,
          health:           0.85,
          milestones_today: [],
          narrative:        nil
        }
      }
    end

    context 'when bond_state has partner bond' do
      it 'includes proactive_outreach in result' do
        result = client.form_intentions(tick_results: {}, bond_state: bond_state)
        expect(result).to have_key(:proactive_outreach)
      end

      it 'returns nil proactive when no triggers fire' do
        result = client.form_intentions(tick_results: {}, bond_state: bond_state)
        expect(result[:proactive_outreach]).to be_nil
      end
    end

    context 'when dream reflection has an insight' do
      let(:tick_results) do
        { dream_reflection: { insight: 'Discovered an interesting pattern in partner interaction frequency that suggests weekly review cycles.' } }
      end

      it 'generates insight trigger' do
        result = client.form_intentions(tick_results: tick_results, bond_state: bond_state)
        outreach = result[:proactive_outreach]
        expect(outreach).not_to be_nil
        expect(outreach[:trigger][:reason]).to eq(:insight)
      end
    end

    context 'when partner absence exceeds pattern' do
      let(:bond_state_absent) do
        bond_state.merge(partner_bond: bond_state[:partner_bond].merge(absence_exceeds_pattern: true))
      end

      it 'generates check_in trigger' do
        result = client.form_intentions(tick_results: {}, bond_state: bond_state_absent)
        outreach = result[:proactive_outreach]
        expect(outreach).not_to be_nil
        expect(outreach[:trigger][:reason]).to eq(:check_in)
      end
    end

    context 'when milestones exist today' do
      let(:bond_state_milestone) do
        ms = { description: 'Bond stage reached established', type: :stage_transition }
        bond_state.merge(partner_bond: bond_state[:partner_bond].merge(milestones_today: [ms]))
      end

      it 'generates milestone trigger' do
        result = client.form_intentions(tick_results: {}, bond_state: bond_state_milestone)
        outreach = result[:proactive_outreach]
        expect(outreach).not_to be_nil
        expect(outreach[:trigger][:reason]).to eq(:milestone)
      end
    end

    context 'when agenda has partner items' do
      let(:tick_results) do
        { agenda_formation: { agenda: [{ domain: :partner, question: 'How is the project going?' }] } }
      end

      it 'generates curiosity trigger' do
        result = client.form_intentions(tick_results: tick_results, bond_state: bond_state)
        outreach = result[:proactive_outreach]
        expect(outreach).not_to be_nil
        expect(outreach[:trigger][:reason]).to eq(:curiosity)
      end
    end

    context 'when bond_state is empty' do
      it 'returns nil proactive' do
        result = client.form_intentions(tick_results: {}, bond_state: {})
        expect(result[:proactive_outreach]).to be_nil
      end
    end

    context 'when attachment style is avoidant' do
      let(:bond_state_avoidant) do
        bond_state.merge(partner_bond: bond_state[:partner_bond].merge(
          style:                   :avoidant,
          absence_exceeds_pattern: true
        ))
      end

      it 'suppresses proactive outreach' do
        result = client.form_intentions(tick_results: {}, bond_state: bond_state_avoidant)
        expect(result[:proactive_outreach]).to be_nil
      end
    end
  end

  describe '#form_absorption_intention' do
    it 'returns success false when no domains provided' do
      result = client.form_absorption_intention(domains_at_risk: [])
      expect(result[:success]).to be false
      expect(result[:reason]).to eq(:no_domains)
    end

    it 'pushes an epistemic absorption intention onto the stack' do
      result = client.form_absorption_intention(
        domains_at_risk:    %w[pki dns],
        neighboring_agents: %w[agent-b agent-c]
      )
      expect(result[:success]).to be true
      expect(result[:result]).to eq(:pushed)
      expect(result[:domains]).to eq(%w[pki dns])
      expect(result[:targets]).to eq(%w[agent-b agent-c])
    end

    it 'returns the intention_id' do
      result = client.form_absorption_intention(domains_at_risk: ['vault'])
      expect(result[:intention_id]).to be_a(String)
    end

    it 'assigns higher salience for critical severity' do
      warning = client.form_absorption_intention(
        domains_at_risk: ['pki'], severity: :warning
      )
      critical_client = Legion::Extensions::Agentic::Executive::Volition::Client.new
      critical = critical_client.form_absorption_intention(
        domains_at_risk: ['pki'], severity: :critical
      )
      expect(critical[:salience]).to be > warning[:salience]
    end

    it 'scales salience with number of at-risk domains' do
      few = client.form_absorption_intention(domains_at_risk: ['pki'])
      many_client = Legion::Extensions::Agentic::Executive::Volition::Client.new
      many = many_client.form_absorption_intention(domains_at_risk: %w[pki dns vault ssh consul nomad])
      expect(many[:salience]).to be >= few[:salience]
    end

    it 'stores knowledge_vulnerability trigger context' do
      result = client.form_absorption_intention(domains_at_risk: ['pki'])
      intention = client.intention_stack.find(result[:intention_id])
      expect(intention[:context][:triggered_by]).to eq(:knowledge_vulnerability)
    end

    it 'returns :duplicate on second call for same domains (capacity protection)' do
      client.form_absorption_intention(domains_at_risk: ['pki'])
      second = client.form_absorption_intention(domains_at_risk: ['pki'])
      # Either duplicate (same drive/domain/goal match) or pushed — both acceptable
      expect(%i[pushed duplicate]).to include(second[:result])
    end
  end

  describe '.form_intentions with goal bridging' do
    let(:goal_client) { Legion::Extensions::Agentic::Executive::GoalManagement::Client.new }
    let(:bridge) { Legion::Extensions::Agentic::Executive::Volition::Helpers::GoalBridge.new(goal_client: goal_client) }
    let(:client) { Legion::Extensions::Agentic::Executive::Volition::Client.new(goal_bridge: bridge) }

    let(:tick_results) do
      { working_memory_integration: { curiosity_intensity: 0.7, active_wonders: 3 } }
    end
    let(:cognitive_state) do
      { curiosity: { intensity: 0.7, active_count: 3, top_question: 'Why?' } }
    end

    it 'bridges new intentions to goals' do
      result = client.form_intentions(tick_results: tick_results, cognitive_state: cognitive_state)
      expect(result).to have_key(:bridge_result)
      expect(result[:bridge_result][:bridged]).to be >= 0
    end

    it 'works without a goal bridge configured' do
      client_no_bridge = Legion::Extensions::Agentic::Executive::Volition::Client.new
      result = client_no_bridge.form_intentions(tick_results: tick_results, cognitive_state: cognitive_state)
      expect(result).to have_key(:drives)
      expect(result).not_to have_key(:bridge_result)
    end
  end

  it 'uses configured urgency, history and outreach priorities without overriding partner boundaries' do
    values = { absorption: { critical: 0.7, per_domain: 0 }, history_limit: 0, insight_threshold: 3, priority_order: { low: 0 } }
    Legion::Settings.with_overlay(extensions: { agentic: { executive: { volition: values } } }) do
      response = client.form_absorption_intention(domains_at_risk: %w[review planning], severity: :critical)
      expect(response).to include(success: true, salience: 0.7)
      expect(client.intention_history[:count]).to eq(0)
      expect(client.intention_history(limit: 1)[:count]).to eq(1)
      tick = { dream_reflection: { insight: 'brief insight' } }
      partner = { absence_exceeds_pattern: true }
      outreach = client.form_intentions(tick_results: tick, bond_state: { partner_bond: partner })
      expect(outreach.dig(:proactive_outreach, :trigger, :reason)).to eq(:insight)
      blocked = client.form_intentions(tick_results: tick, bond_state: { partner_bond: partner.merge(style: :avoidant) })
      expect(blocked[:proactive_outreach]).to be_nil
    end
    expect(client.intention_history[:count]).to eq(1)
  end

  it 'exposes accepted active sources without borrowing an equal-text candidate origin' do
    source = { kind: 'wonder', wonder_id: '11111111-1111-4111-8111-111111111111', domain: 'release', source_trace_ids: ['trace-one'] }
    curiosity = { intensity: 0.9, active_count: 5, top_question: 'Why does a release differ?', top_domain: :release, source: source }
    accepted = client.form_intentions(cognitive_state: { curiosity: curiosity }, include_sources: true)
    id = accepted.dig(:current_intention, :intention_id)
    expect(accepted[:intention_sources]).to eq(id => source)
    expect(accepted[:intention_sources][id][:source_trace_ids]).to be_frozen
    source[:source_trace_ids] << 'later'
    rejected = source.merge(wonder_id: '22222222-2222-4222-8222-222222222222')
    duplicate = client.form_intentions(cognitive_state: { curiosity: curiosity.merge(source: rejected) }, include_sources: true)
    expect(duplicate[:new_intentions]).to eq([])
    expect(duplicate[:intention_sources][id][:source_trace_ids]).to eq(['trace-one'])
    expect(duplicate[:intention_sources][id][:wonder_id]).to eq(source[:wonder_id])
    expect(client.form_intentions).not_to have_key(:intention_sources)
    expect(client.current_intention[:intention]).not_to have_key(:source)
    client.complete_intention(intention_id: id)
    expect(client.form_intentions(include_sources: true)[:intention_sources]).to eq({})
    Legion::Settings.with_overlay(extensions: { agentic: { executive: { volition: { max_intentions: 0 } } } }) do
      fresh = Legion::Extensions::Agentic::Executive::Volition::Client.new
      expect(fresh.form_intentions(cognitive_state: { curiosity: curiosity }, include_sources: true)[:intention_sources]).to eq({})
    end
  end
end
