# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Agentic::Executive, 'runner logging' do
  it 'keeps owned implementation methods public while retaining Ruby initialization protocols' do
    pending = [described_class]
    seen = {}.compare_by_identity
    protocols = %i[initialize initialize_copy initialize_dup initialize_clone]
    until pending.empty?
      owner = pending.pop
      next if seen[owner]

      seen[owner] = true
      expect(owner.private_instance_methods(false) - protocols).to be_empty, owner.name
      expect(owner.singleton_class.private_instance_methods(false) - protocols).to be_empty, owner.name
      owner.constants(false).each do |name|
        nested = owner.const_get(name, false)
        pending << nested if nested.is_a?(Module) && nested.name&.start_with?("#{described_class.name}::")
      end
    end
  end

  it 'keeps implementation support outside the native discovered operation inventory' do
    namespaces = [described_class::Runners]
    described_class.constants(false).each do |name|
      component = described_class.const_get(name, false)
      namespaces << component.const_get(:Runners, false) if component.is_a?(Module) && component.const_defined?(:Runners, false)
    end
    runners = namespaces.flat_map { |namespace| namespace.constants(false).map { |name| namespace.const_get(name, false) } }
    expect(runners.size).to eq(24)
    support = %i[
      default_engine engine controller fatigue_engine chunking_engine flexibility_engine resolve_engine
      feedback_listener inhibition_store detect_impulse_triggers detect_emotional_impulse detect_competitive_impulse detect_reactive_impulse
      load_model compute_history_stats plan_store check_stale_plans advance_ready_steps prospective_engine
      accepted_sources intention_stack format_intention evaluate_proactive_outreach collect_proactive_triggers
      goal_receipt tracked? skipped? receipt
    ]
    runners.each do |runner|
      operations = runner.public_instance_methods(false) | runner.methods(false)
      expect(operations).not_to be_empty
      expect(operations & support).to be_empty, runner.name
    end
  end

  it 'preserves historical keyword-as-positional Hash and explicit Hash calls' do
    drives = { curiosity: 0.4, corrective: 0.0 }
    result = Legion::Extensions::Agentic::Executive::Volition::Helpers::DriveSynthesizer.weighted_drives(**drives)
    expect(result).to eq(Legion::Extensions::Agentic::Executive::Volition::Helpers::DriveSynthesizer.weighted_drives(drives))
    expect(result).to include(curiosity: include(raw: 0.4), corrective: include(raw: 0.0))
    goal = { content: 'review release', domain: :perception, priority: 0.0 }
    implicit = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Decomposer.decompose_heuristic(**goal)
    explicit = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Decomposer.decompose_heuristic(goal)
    expect(implicit).to eq(explicit)
    expect(implicit).to all(include(priority: 0.0, domain: :perception))
  end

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

  describe 'direct queries' do
    let(:arguments) do
      {
        get_routine:         { routine_id: 'private routine' },
        get_task:            { task_id: 'private task' },
        debt_by_type:        { debt_type: :private_type },
        debt_by_domain:      { domain: 'private domain' },
        demands_by_severity: { severity: :private_severity },
        demands_by_domain:   { domain: :private_domain }
      }
    end

    {
      Autopilot:            %i[autopilot_routines novel_routines most_familiar get_routine autopilot_status],
      CognitiveDebt:        %i[debt_by_type debt_by_domain most_costly oldest_debts],
      Compass:              %i[list_biases compass_status],
      Control:              %i[current_control_mode top_control_goal cognitive_control_stats],
      Disengagement:        %i[cognitive_disengagement_stats],
      DissonanceResolution: %i[ongoing_dissonance_report most_tense_report strategy_effectiveness_report dissonance_report dissonance_resolution_stats],
      DualProcess:          %i[system_usage_stats dual_process_stats],
      Dwell:                %i[current_topic sticky_topics ruminating_topics most_engaging dwell_report status],
      ExecutiveFunction:    %i[executive_function_stats],
      Flexibility:          %i[current_task_set available_sets flexibility_level cognitive_flexibility_stats],
      FlexibilityTraining:  %i[hardest_switches easiest_switches list_tasks get_task list_trials],
      Inertia:              %i[average_inertia overall_flexibility inertia_report],
      Inhibition:           %i[inhibition_stats],
      LoadBalancing:        %i[most_loaded_report cognitive_load_balance_report cognitive_load_balancing_stats],
      Triage:               %i[active_demands red_demands demands_by_severity demands_by_domain capacity_status triage_report],
      Volition:             %i[current_intention volition_status intention_history],
      WorkingMemory:        %i[buffer_status working_memory_stats]
    }.each do |component, operations|
      operations.each do |operation|
        it "emits one bounded lazy debug event for #{component} #{operation} and returns the same result" do
          client = described_class.const_get(component, false)::Client.new
          params = arguments.fetch(operation, {})
          baseline = client.public_send(operation, **params)

          expect(client.log).to receive(:debug).once do |*positional, &entry|
            expect(positional).to be_empty
            expect(entry.call).to match(/\A\[[a-z_]+\] action=#{operation}(?: [a-z_]+=(?:true|false|\d+(?:\.\d+)?)){1,2}\z/)
          end
          expect(client.public_send(operation, **params)).to eq(baseline)
        end
      end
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

  it 'reports the original argument error and helper backtrace while preserving the runner response' do
    compass = described_class::Compass::Client.new
    goals = described_class::Disengagement::Client.new
    [
      [compass, :take_bearing, { direction: :missing, context: 'sample context' }],
      [compass, :register_bias, { bias_type: :missing, domain: :general }],
      [compass, :calibrate, { bias_id: 'missing' }],
      [goals, :check_goal_progress, { goal_id: 'missing', new_progress: 0.5 }],
      [goals, :assess_goal_disengagement, { goal_id: 'missing' }],
      [goals, :disengage_from_goal, { goal_id: 'sample-id', reason: :missing }]
    ].each do |client, operation, arguments|
      reported = nil
      expect(client).to receive(:handle_exception).with(an_instance_of(ArgumentError), level: :warn, operation: operation) do |exception, **|
        reported = exception
      end
      result = client.public_send(operation, **arguments)
      expect(reported.backtrace.first).to include('/helpers/')
      expect(reported.message).to include('missing')
      expect(reported.message).not_to include('sample context')
      expect(result).to eq(success: false, error: reported.message)
    end
  end
end
