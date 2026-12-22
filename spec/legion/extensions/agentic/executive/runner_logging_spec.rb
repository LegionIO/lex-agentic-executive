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

  it 'reports only counts for matching working memory lookups and interference checks' do
    client = described_class::WorkingMemory::Client.new
    item = client.store_item(content: 'private item', tags: ['private tag']).fetch(:item)
    messages = []
    allow(client.log).to receive(:debug) { |&entry| messages << entry.call }
    expect(client.retrieve_by_tag(tag: 'private tag')).to include(count: 1)
    expect(client.retrieve_by_type(buffer_type: :episodic)).to include(count: 1)
    expect(client.retrieve_item(id: item[:id])).to include(success: true)
    expect(client.find_interference(id: item[:id])).to include(count: 0)
    expect(messages.size).to eq(4)
    expect(messages.join).not_to include(item[:id].to_s, 'private')
  end

  it 'reports the measured switching cost without either private task ID' do
    client = described_class::FlexibilityTraining::Client.new
    expect(client.log).to receive(:debug) do |&entry|
      expect(entry.call).to eq('[flexibility_training] action=switch_cost_between cost=0.0')
    end
    expect(client.switch_cost_between(from_task_id: 'private source', to_task_id: 'private target')).to include(average_switch_cost: 0.0)
  end

  it 'reports invalid arguments with their backtrace while returning the original error to the caller' do
    compass = described_class::Compass::Client.new
    goals = described_class::Disengagement::Client.new
    [
      [compass, :take_bearing, { direction: :private, context: 'private' }],
      [compass, :register_bias, { bias_type: :private, domain: :general }],
      [compass, :calibrate, { bias_id: 'private' }],
      [goals, :check_goal_progress, { goal_id: 'private', new_progress: 0.5 }],
      [goals, :assess_goal_disengagement, { goal_id: 'private' }],
      [goals, :disengage_from_goal, { goal_id: 'private', reason: :private }]
    ].each do |client, operation, arguments|
      expect(client).to receive(:handle_exception).with(an_instance_of(ArgumentError), level: :warn, operation: operation) do |exception, **|
        expect(exception.message).not_to include('private')
        expect(exception.backtrace.first).to include('/helpers/')
      end
      expect(client.public_send(operation, **arguments)).to include(success: false, error: a_string_including('private'))
    end
  end
end
