# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Agentic::Executive, 'runner logging' do
  {
    Autopilot:            [:register_routine, { pattern: 'private pattern' }],
    Chunking:             [:add_item, { content: 'private item' }],
    CognitiveDebt:        [:create_debt, { label: 'private debt', debt_type: :deferred_decision }],
    Compass:              [:take_bearing, { direction: :north, context: 'private context' }],
    Control:              [:set_control_goal, { description: 'private objective' }],
    DecisionFatigue:      [:make_decision, { label: 'private decision' }],
    Disengagement:        [:create_disengagement_goal, { label: 'private goal', domain: :general }],
    DissonanceResolution: [:create_dissonance_conflict, { belief_a: 'private first', belief_b: 'private second' }],
    DualProcess:          [:register_heuristic, { pattern: 'private query', domain: :general, response: 'private answer' }],
    Dwell:                [:add_topic, { content: 'private topic' }],
    ExecutiveFunction:    [:inhibit, { target: 'private target' }],
    Flexibility:          [:create_task_set, { name: 'private set' }],
    FlexibilityTraining:  [:register_task, { name: 'private task', domain: :logical }],
    Inertia:              [:form_belief, { content: 'private belief' }],
    Inhibition:           [:evaluate_impulse, { action: 'private action', type: :reactive }],
    Load:                 [:report_intrinsic, { amount: 0.1, source: 'private source' }],
    LoadBalancing:        [:register_cognitive_subsystem, { name: 'private subsystem' }],
    Planning:             [:create_plan, { goal: 'private plan' }],
    ProspectiveMemory:    [:create_intention, { description: 'private trigger', trigger_type: :event_based, trigger_condition: 'private condition' }],
    Triage:               [:add_demand, { description: 'private demand' }],
    WorkingMemory:        [:store_item, { content: 'private content' }]
  }.each do |component, (operation, arguments)|
    it "logs #{component} #{operation} through the client helper without echoing its input" do
      client = described_class.const_get(component, false)::Client.new
      messages = []
      allow(client.log).to receive(:debug) { |&entry| messages << entry.call }
      allow(client.log).to receive(:info) { |entry| messages << entry }
      allow(client.log).to receive(:warn) { |entry| messages << entry }

      result = client.public_send(operation, **arguments)
      expect(result).to be_a(Hash)
      expect(result[:success]).not_to be(false)
      expect(messages).to include(a_string_including("action=#{operation}"))
      expect(messages.join).not_to include('private')
    end
  end

  it 'keeps the inhibition history available while logging only its size' do
    client = described_class::Inhibition::Client.new
    client.evaluate_impulse(action: 'private action')
    expect(client.log).to receive(:debug) do |&entry|
      expect(entry.call).to eq('[inhibition] action=inhibition_history count=1')
    end
    expect(client.inhibition_history).to include(total: 1, log: an_array_matching([a_kind_of(Hash)]))
  end
end
