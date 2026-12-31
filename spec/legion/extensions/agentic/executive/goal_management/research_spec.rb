# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/agentic/executive/goal_management/work_cycle'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle, 'hosted research' do
  include_context 'with Executive goal settings'

  let(:owner) { 'a' * 64 }
  let(:operation_id) { 'c' * 64 }
  let(:operation) { { id: operation_id, kind: 'initiative', owner: owner, key: 'global' } }
  let(:mind) { double('leased operation') }
  let(:calls) { [] }
  let(:requests) { [] }
  let(:notes) { Legion::Extensions::Agentic::Executive::KNOWLEDGE_RETRIEVE }
  let(:apollo) { Legion::Extensions::Agentic::Executive::APOLLO_QUERY }
  let(:review) { Legion::Extensions::Agentic::Executive::PLEXUS_REVIEW }
  let(:names) { [notes, apollo, review, 'legion.run_task'] }
  let(:live) { { owner: owner, revision: 'v1', ready: true, current: true } }
  let(:server) { double('identity-bound MCP server') }
  let(:inventory) { nil }
  let(:plan) do
    { objective: 'Plan a release verification', benefit: 'Validate the actual release', steps: ['Inspect release notes'], criteria: ['Name one rollback check'] }
  end
  let(:request) do
    Legion::Extensions::Agentic::Executive::GoalManagement.pursuit_request(
      step: { stage: 'work', need: { kind: 'need', topic: 'rollback', value: 'Verify rollback before deployment' },
              approach: 'checklist', plan: plan }
    )
  end
  let(:claim) { { operation_id: operation_id, step: { stage: 'work' }, owner: owner, request: request } }
  let(:choices) do
    [
      { action: notes, question: 'Which release notes describe rollback?' },
      { action: apollo, question: 'What is known about release twenty?' },
      { action: review, question: 'Would a queue round-trip catch a rollback error?' }
    ]
  end
  let(:next_choice) { -> { choices.shift } }
  let(:grant) do
    lambda do |current:, operation_id:, names:|
      raise 'unscheduled activity' unless current.call && operation_id == operation.fetch(:id)
      raise 'unexpected tool' unless (names - Legion::Extensions::Agentic::Executive::RESEARCH_OPERATIONS.values).empty?

      server
    end
  end
  let(:draft) { { title: 'Queue check', body: 'Validate the archived queue and preserve the result during rollback.' } }
  let(:ask) do
    lambda do |request:|
      requests << request
      research = request[:input][:stage] == 'research'
      { success: true, data: research ? next_choice.call : draft }
    end
  end
  let(:payloads) do
    {
      notes  => { success: true, sources: [{ id: 52, content: 'Release twenty stores a queue event.', source_file: 'release.md' }] },
      apollo => { success: true, entries: [{ id: 92, content: 'Replay the old consumer first.', source_agent: 'local' }] },
      review => { success: true, status: 'completed', outcome: 'disagreement', session_id: 'review-33', turns: 2,
                  transcript: [{ producer: 'reader', content: 'Check both sides.' }, { producer: 'writer', content: 'Verify the old route.' }] }
    }
  end
  let(:steps) { [] }
  let(:reviews) { [] }
  let(:cycle) do
    described_class.new(
      mind: mind, ready: -> { live[:ready] }, owner: ->(owner:) { owner == live[:owner] },
      revision: -> { live[:revision] }, ask: ask, research: grant, operation: operation, inventory: inventory
    )
  end

  before do
    stub_const('Legion::Extensions::Llm::Plexus', Module.new { def self.default_settings = { tool_choice: :auto } })
    allow(mind).to receive(:reserve_work).with(operation: operation) { |&permitted| claim if permitted.call(owner) }
    allow(mind).to receive(:current_work?) { |claim:| live[:current] && claim[:owner] == owner }
    allow(mind).to receive(:finish_work) do |claim:, response:, &permitted|
      raise 'stale or modified claim' unless claim[:request] == request && permitted.call

      steps << response
      reviews << claim.fetch(:research_turns, [])
      { status: :drafted, stage: 'work' }
    end
    allow(server).to receive(:handle_json) do |body|
      packet = Legion::JSON.load(body)
      raise 'invalid request' unless packet[:jsonrpc] == '2.0'

      result = if packet[:method] == 'tools/list'
                 { tools: names.map { |name| { name: name } } }
               else
                 raise 'invalid method' unless packet[:method] == 'tools/call'

                 calls << packet
                 live[:during_tool]&.call(packet)
                 business = payloads.fetch(packet[:params][:name])
                 { content: [{ type: 'text', text: Legion::JSON.dump(business) }] }
               end
      Legion::JSON.dump({ jsonrpc: '2.0', id: packet[:id], result: result })
    end
  end

  it 'carries the actual observations into later decisions and drafting with one scoped receipt per call' do
    before = Legion::Settings.dig(:extensions, :llm, :plexus)
    live[:during_tool] = lambda do |packet|
      next unless packet[:params][:name] == review

      expect(Legion::Settings[:extensions][:llm][:plexus]).to include(
        tool_choice: :none, deathmatch_turns: 2, review_limit: 0, review_depth: 0
      )
    end
    expect(cycle.call).to eq(initiative: { status: :drafted, stage: 'work' })
    expect(calls.map { |packet| packet[:params][:name] }).to eq([notes, apollo, review])
    expect(calls.map { |packet| packet[:params][:arguments].keys }).to eq([[:question], %i[query limit], [:question]])
    expect(requests.map { |row| row[:input][:stage] }).to eq(%w[research research research work])
    expect(requests.take(3)).to all(include(max_tokens: 4_096))
    expect(requests.last).not_to have_key(:max_tokens)
    expect(requests.map { |row| row[:history].length }).to eq([0, 2, 4, 6])
    expect(requests.map { |row| row[:conversation_id] }.uniq).to eq([operation_id])
    expect(requests.first[:input][:available]).to contain_exactly(notes, apollo, review)
    expect(requests[1].dig(:input, :observation, :sources, 0)).to include(content: 'Release twenty stores a queue event.', id: 52)
    expect(requests[2].dig(:input, :observation, :sources, 0)).to include(content: 'Replay the old consumer first.', id: 92)
    expect(requests.last.dig(:input, :observation, :sources).map { |row| row[:content] }).to eq(['Check both sides.', 'Verify the old route.'])
    expect(requests.last[:history].map { |row| row[:role] }).to eq(%i[user assistant] * 3)
    expect(Legion::JSON.dump(requests.last)).to include('Release twenty', 'Replay the old consumer')
    expect(Legion::Settings.dig(:extensions, :llm, :plexus)).to eq(before)
    expect(steps.first[:research].map { |row| row[:id] }).to eq(calls.map { |row| row[:id] })
    expect(steps.first[:research].first[:sources].first).to eq(id: 52, digest: Digest::SHA256.hexdigest('Release twenty stores a queue event.'))
    expect(Legion::JSON.dump(steps)).not_to include('Release twenty', 'Replay the old consumer', 'Check both sides.')
  end

  it 'allows early completion without inventing tool observations or preventing an ordinary draft' do
    choices.replace([{ action: 'done', question: '' }])
    cycle.call
    expect(calls).to be_empty
    expect(requests.last).to eq(request)
    expect(steps).to eq([{ success: true, data: draft }])
    expect(reviews.first).to contain_exactly(include(action: 'done', status: 'done', sources: []))
  end

  describe 'other scheduled phases' do
    let(:verdict) { { passed: true, quotes: ['Validate the archived queue'], reason: 'The rollback check covers the queue.' } }
    let(:ask) do
      lambda do |request:|
        requests << request
        stage = request[:input][:stage]
        data = { 'plan' => plan, 'work' => draft, 'verify' => verdict }
        { success: true, data: stage == 'research' ? next_choice.call : data.fetch(stage) }
      end
    end

    def stage(name, need: nil, **)
      step = request[:input].merge(stage: name, plan: plan, artifact: draft)
      request.replace(Legion::Extensions::Agentic::Executive::GoalManagement.pursuit_request(step: step))
      claim[:step][:stage] = name
      claim[:research_need] = need
      claim.merge!(next_action: :review_reference, context_revision: 'd' * 64) if need == :approved_reference
    end

    it 'plans against an approved reference and uses the actual result before writing criteria' do
      stage('plan', need: :approved_reference)
      choices.replace([choices.first, { action: 'done', question: '' }])
      cycle.call
      expect(calls.map { |call| call[:params][:name] }).to eq([notes])
      expect(requests.map { |row| row.dig(:input, :stage) }).to eq(%w[research research plan])
      expect(requests.first[:input]).to include(phase: 'plan')
      expect(requests.last.dig(:input, :observation, :sources, 0, :id)).to eq(52)
      expect(steps).to eq([{ success: true, data: plan }])
      expect(reviews.first.first).to include(tool: notes, question: 'Which release notes describe rollback?', provided_to: %w[research plan])
      expect(reviews.first.last).to include(action: 'done', sources: [])
    end

    it 'uses a separate verification conversation for a current independent check' do
      choices.replace([choices.last, { action: 'done', question: '' }])
      cycle.call
      claim[:prior_research] = reviews.first.map { |row| row.merge(outcome: 'drafted') }
      claim[:research_issue] = reviews.first.first.slice(:id, :assessment)
      requests.clear
      calls.clear
      steps.clear
      stage('verify', need: :independent_check)
      choices.replace([{ action: notes, question: 'Which consumer is supported?' }, { action: 'done', question: '' }])
      cycle.call
      expect(requests.first[:history]).to eq([])
      expect(requests.first.dig(:input, :goal)).to include(artifact: draft)
      expect(requests.first.dig(:input, :available)).to contain_exactly(notes, apollo)
      expect(Legion::JSON.dump(requests)).not_to include('a queue round-trip', 'Check both sides.', 'Verify the old route.', 'disagreement')
      expect(requests.first.dig(:input, :phase)).to eq('verify')
      expect(requests.last.dig(:input, :observation, :sources, 0)).to include(id: 52)
      expect(reviews.last.first).to include(provided_to: %w[research verify])
      expect(steps).to eq([{ success: true, data: verdict }])
    end

    it 'ignores a fabricated issue and an older tool question when no live work receipt supports them' do
      stage('verify', need: :independent_check)
      claim[:research_issue] = { id: '1' * 64, assessment: 'disagreement' }
      claim[:technical_question] = 'Repeat this old question'
      expect(grant).not_to receive(:call)
      cycle.call
      expect(requests).to eq([request])
    end

    it 'keeps ordinary stages and mismatched need labels on their existing single-request path' do
      expect(grant).not_to receive(:call)
      [%w[plan approved_reference], ['plan', :independent_check], ['verify', :approved_reference], ['verify', nil], ['plan', nil]].each do |name, need|
        stage(name, need: need)
        cycle.call
      end
      expect(requests.size).to eq(5)
      expect(reviews).to all(be_empty)
    end

    it 'honors stage switches and never executes tools when a plan has no current grant' do
      stage('plan', need: :approved_reference)
      policy[:research] = { stages: { plan: false } }
      expect(grant).not_to receive(:call)
      cycle.call
      expect(requests).to eq([request])
    end
  end

  it 'returns a provider timeout to the idle budget without immediately starting another model request' do
    expect(ask).to receive(:call).once.with(request: hash_including(input: hash_including(stage: 'research')))
                                 .and_return(success: false, reason: :timeout, raw: 'discard')
    cycle.call
    expect(steps).to eq([{ success: false, reason: :timeout }])
    expect(reviews.first).to contain_exactly(include(action: 'stop', status: 'failed', provided_to: []))
    expect(calls).to be_empty
  end

  it 'respects a tighter operator budget and records an incomplete choice without executing tools or drafting' do
    policy[:research] = { max_output_tokens: 384 }
    expect(ask).to receive(:call).once.with(request: hash_including(max_tokens: 384, input: hash_including(stage: 'research')))
                                 .and_return(success: false, reason: :invalid_output)
    cycle.call
    expect(steps).to eq([{ success: false, reason: :invalid_output }])
    expect(reviews.first).to contain_exactly(include(action: 'stop', round: 1, status: 'failed', sources: [], provided_to: []))
    expect(calls).to be_empty
  end

  it 'stops before the next call if the admission deadline expires while choosing' do
    now = 1.0
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
    policy[:research] = { max_elapsed_seconds: 2 }
    allow(next_choice).to receive(:call) do
      now += 2
      choices.shift
    end
    cycle.call
    expect(calls).to be_empty
    expect(steps).to eq([{ success: true, data: draft }])
    expect(reviews.first).to contain_exactly(include(action: 'stop', status: 'budget', tool: notes))
  end

  it 'rejects the operation when the research policy changes during a lookup' do
    live[:during_tool] = ->(_packet) { policy[:research] = { tools: { knowledge: false } } }
    expect(cycle.call).to eq({})
    expect(calls.size).to eq(1)
    expect(requests.size).to eq(1)
    expect(steps).to be_empty
  end

  it 'does not contact the tool host for a disabled policy' do
    policy[:research] = { enabled: false }
    expect(server).not_to receive(:handle_json)
    cycle.call
    expect(requests).to eq([request])
  end

  it 'requires a scoped provider even when the framework has a global MCP server' do
    allow(grant).to receive(:call).and_return(nil)
    cycle.call
    expect(calls).to be_empty
    expect(requests).to eq([request])
    expect(reviews.first).to contain_exactly(include(action: 'stop', status: 'unavailable', sources: []))
  end

  it 'limits queries, complete returned items and bytes using the current settings' do
    policy[:research] = { max_rounds: 1, max_items: 2, max_output_tokens: 202, evidence_bytes: 290, tools: { apollo: false, plexus: false } }
    payloads[notes][:sources].push({ id: 53, content: 'x' * 300 }, { id: 54, content: 'out of range' })
    cycle.call
    expect(requests.first[:max_tokens]).to eq(202)
    expect(requests.first[:input][:available]).to eq([notes])
    expect(calls.size).to eq(1)
    expect(requests.last[:input][:observation][:sources].map { |source| source[:id] }).to eq([52])
  end

  it 'never grants a tool by name alone or honors model-selected identity, limits or providers' do
    [
      { action: 'legion.run_task', question: 'invented' },
      { action: notes, question: 'test', request_identity: { id: 42 } },
      { action: review, question: 'check', participants: ['model'], max_turns: 0 },
      { action: notes, question: 'x' * 513 },
      { action: notes, question: '   ' },
      { action: notes, question: { query: 'nested' } }
    ].each do |choice|
      choices.replace([choice])
      cycle.call
    end
    expect(calls).to be_empty
    expect(steps).to all(eq(success: true, data: draft))
  end

  it 'honors the actual tool grant even when the model supplies an implemented name' do
    names.delete(notes)
    cycle.call
    expect(calls).to be_empty
    expect(requests.first[:input][:available]).to contain_exactly(apollo, review)
  end

  it 'never offers Plexus on hosts without control of its nested tool choice' do
    allow(Legion::Extensions::Llm::Plexus).to receive(:default_settings).and_return({})
    choices.replace([choices.last])
    cycle.call
    expect(requests.first[:input][:available]).not_to include(review)
    expect(calls).to be_empty
  end

  it 'does not activate an optional plugin for which Bundler has loaded only VERSION' do
    plugin = stub_const('Legion::Extensions::Llm::Plexus', Module.new)
    plugin.const_set(:VERSION, '9.9.9')
    expect(Legion::Extensions::Agentic::Executive::GoalManagement::Research.available_tools).to contain_exactly(notes, apollo)
  end

  it 'admits a backported Plexus interface when it provides the nested tool control' do
    Legion::Extensions::Llm::Plexus.const_set(:VERSION, '0.1.0')
    expect(Legion::Extensions::Agentic::Executive::GoalManagement::Research.available_tools).to include(review)
  end

  it 'keeps a technical question separate from evidence and a personal claim' do
    claim[:technical_question] = 'Could the previous release be checked for a stale route?'
    choices.replace([{ action: 'done', question: '' }])
    cycle.call
    expect(requests.first[:input][:goal]).to include(technical_question: claim[:technical_question])
    expect(requests.last).to eq(request)
    expect(steps.first).not_to have_key(:research)
  end

  context 'with a scoped technical question' do
    let(:report) { Legion::Extensions::Agentic::Executive::SYNAPSE_REFLECTION }
    let(:target) { { runner_class: 'Example::Runners::Delivery', function: 'send_item' } }

    before do
      plugin = stub_const('Legion::Extensions::Synapse::Runners::GaiaReport', Module.new)
      allow(plugin).to receive(:definition_for).with(:gaia_reflection).and_return(outputs: { workflow_outcomes_1h: { type: :array } })
      names << report
      claim[:technical_question] = 'Which deliveries were confirmed?'
      choices.replace([{ action: report, question: 'Check recent deliveries.' }, { action: 'done', question: '' }])
    end

    it 'only admits measured rows for the host-supplied runner and function' do
      claim[:technical_target] = target
      row = { synapse_id: 14, runner: target[:runner_class], function: 'send_item', signals: 4, outcomes: { success: 1, failed: 2, pending: 1 } }
      payloads[report] = {
        success: true, pending_reviews: [{ id: 51 }], workflow_outcomes_1h: [
          row.merge(runner: 'Other'), row.merge(function: 'other'), row.merge(outcomes: { pending: 4 }), row
        ]
      }
      cycle.call
      expect(calls.map { |packet| packet[:params] }).to eq([{ name: report, arguments: {} }])
      sources = requests.last[:input][:observation][:sources]
      expect(sources.size).to eq(1)
      counts = Legion::JSON.load(sources.first.fetch(:content))[:workflow_outcomes_1h]
      expect(counts).to eq(runner: target[:runner_class], function: 'send_item', confirmed_successes: 1, confirmed_failures: 2)
      expect(steps.first[:research].first[:sources]).to contain_exactly(include(id: 14))
    end

    it 'does not offer a broad workflow report when the host has no unique target' do
      cycle.call
      expect(requests.first[:input][:available]).not_to include(report)
      expect(calls).to be_empty
    end

    it 'calls a no-argument report once even when a later question is worded differently' do
      claim[:technical_target] = target
      payloads[report] = { success: true, workflow_outcomes_1h: [] }
      choices[1] = { action: report, question: 'Which recent deliveries succeeded?' }
      cycle.call
      expect(calls.map { |packet| packet[:params] }).to eq([{ name: report, arguments: {} }])
      expect(requests[1][:input][:available]).to include(notes, apollo)
      expect(requests[1][:input][:available]).not_to include(report)
      expect(requests.last[:input][:observation][:status]).to eq('no_evidence')
    end

    it 'moves to drafting when the sole granted operation has already run' do
      claim[:technical_target] = target
      names.replace([report])
      row = { synapse_id: 14, runner: target[:runner_class], function: 'send_item', signals: 1, outcomes: { success: 1 } }
      payloads[report] = { success: true, workflow_outcomes_1h: [row] }
      cycle.call
      expect(requests.map { |row| row[:input][:stage] }).to eq(%w[research work])
      expect(steps.first[:research].first[:sources]).to contain_exactly(include(id: 14))
    end
  end

  it 'preserves disagreement by withholding a review when only one seat fits' do
    policy[:research] = { max_items: 1 }
    choices.replace([choices.last, { action: 'done', question: '' }])
    cycle.call
    expect(requests.last[:input][:observation][:sources]).to be_empty
    expect(steps.first).not_to have_key(:research)
  end

  it 'stops when a new turn repeats the same lookup' do
    choices.insert(1, { action: notes, question: choices.first[:question].upcase })
    cycle.call
    expect(calls.size).to eq(1)
    expect(requests.last[:input][:observation][:sources].first[:id]).to eq(52)
    expect(reviews.first.last).to include(action: 'stop', status: 'duplicate')
  end

  it 'allows a different query to the same source' do
    choices[1] = { action: notes, question: 'Which release notes contain a follow-up measurement?' }
    choices[2] = { action: 'done', question: '' }
    expected = choices.first(2).map { |choice| { name: notes, arguments: { question: choice[:question] } } }
    cycle.call
    expect(calls.map { |packet| packet[:params] }).to eq(expected)
  end

  it 'keeps both receipts and tells the writer to count a shared passage once' do
    payloads[apollo][:entries] = [payloads[notes][:sources].first.slice(:id, :content)]
    choices[2] = { action: 'done', question: '' }
    cycle.call
    expect(steps.first[:research].map { |call| call[:tool] }).to eq([notes, apollo])
    expect(steps.first[:research].map { |call| call[:sources] }.uniq.size).to eq(1)
    expect(requests.last[:system]).to include('same source identifier and content digest', 'one observation')
  end

  it 'uses the complete question for tool execution but cites copied source passages in the owner review' do
    passage = payloads[notes][:sources].first[:content]
    question = "Which other entry describes this? #{passage}"
    choices[1] = { action: apollo, question: question }
    choices[2] = { action: review, question: "#{passage} Should the release wait?" }
    cycle.call
    expect(calls[1].dig(:params, :arguments, :query)).to eq(question)
    expect(Legion::JSON.dump(requests.last[:history])).to include(passage)
    expect(reviews.first[1][:question]).to eq('Which other entry describes this? [source 1.1]')
    expect(reviews.first.last[:question]).to eq('[source 1.1] Should the release wait?')
    expect(Legion::JSON.dump(reviews)).not_to include(passage)

    claim[:prior_research] = reviews.first
    choices.replace([{ action: apollo, question: question }])
    cycle.call
    expect(calls.size).to eq(3)
    expect(reviews.last.last[:status]).to eq('duplicate')
    expect(Legion::JSON.dump(reviews.last)).not_to include(passage)
  end

  it 'keeps a failed lookup, an acknowledgement and an unfinished review out of evidence' do
    payloads[notes] = { success: false, sources: [{ id: 1, content: 'invalid' }] }
    payloads[apollo] = { action: 'query', entries: [{ id: 1, content: 'invalid' }] }
    payloads[review][:status] = 'requested'
    cycle.call
    expect(steps).to eq([{ success: true, data: draft }])
    expect(requests.drop(1).map { |row| row[:input][:observation][:status] }.uniq).to eq(['no_evidence'])
    expect(requests.drop(1).map { |row| row[:input][:observation][:reason] }).to eq(%w[unavailable unavailable rejected])
    expect(Legion::JSON.dump(requests)).not_to include('invalid')
  end

  it 'discards evidence and skips drafting when live MCP authorization changes' do
    live[:during_tool] = ->(_packet) { names.delete(notes) }
    expect(cycle.call).to eq({})
    expect(calls.size).to eq(1)
    expect(requests.size).to eq(1)
    expect(steps).to be_empty
  end

  it 'abandons the lease when the chosen tool loses its grant during the first selection' do
    allow(next_choice).to receive(:call) do
      names.delete(notes)
      choices.shift
    end
    expect(cycle.call).to eq({})
    expect(calls).to be_empty
    expect(requests.size).to eq(1)
    expect(reviews).to be_empty
    expect(steps).to be_empty
  end

  [{ current: false }, { revision: 'v2' }, { owner: 'other' }, { ready: false }].each do |change|
    it "stops between a model decision and its tool on #{change.keys.first} change" do
      allow(next_choice).to receive(:call) do
        live.merge!(change)
        choices.shift
      end
      expect(cycle.call).to eq({})
      expect(requests.size).to eq(1)
      expect(calls).to be_empty
      expect(steps).to be_empty
    end

    it "discards an observation after a #{change.keys.first} change" do
      live[:during_tool] = ->(_packet) { live.merge!(change) }
      expect(cycle.call).to eq({})
      expect(calls.size).to eq(1)
      expect(requests.size).to eq(1)
      expect(steps).to be_empty
    end
  end

  it 'propagates faulty dispatch and restores nested tool policy' do
    choices.replace([choices.last])
    before = Legion::Settings.dig(:extensions, :llm, :plexus)
    live[:during_tool] = ->(_packet) { raise ArgumentError, 'incorrect SDK arguments' }
    expect { cycle.call }.to raise_error(ArgumentError, 'incorrect SDK arguments')
    expect(Legion::Settings.dig(:extensions, :llm, :plexus)).to eq(before)
    expect(steps).to be_empty
  end

  it 'validates settings before the first model request' do
    policy[:research] = { stages: { plan: 'yes' } }
    expect { cycle.call }.to raise_error(ArgumentError, /stages/)
    policy[:research] = { max_turns_per_goal: 129 }
    expect { cycle.call }.to raise_error(ArgumentError, /max_turns_per_goal/)
    policy[:research] = { plexus_turns: 0 }
    expect { cycle.call }.to raise_error(ArgumentError, /plexus_turns/)
    policy[:research] = { tools: ['legion.run_task'] }
    expect { cycle.call }.to raise_error(ArgumentError, /tools/)
    expect(calls).to be_empty
    expect(requests).to be_empty
  end

  context 'with the optional inventory reader' do
    let(:snapshot) do
      { version: 1, generation: 4, catalog_revision: 'catalog-four', complete: true, reasons: [], unavailable: [],
        operations: [{ description: 'Archive rollback queue events', inputs: {}, outputs: {}, limitations: [], scope: 'local',
                       source: { gem: 'example', version: '1', revision: nil, digest: 'a' * 64 } }],
        offers: [{ description: 'Compare rollback fields', inputs: {}, outputs: {}, limitations: [], scope: 'local',
                   source: { gem: 'example', version: '1', revision: nil, digest: 'b' * 64 } }],
        workflows: [{ description: 'Release rollback workflow', inputs: {}, outputs: {}, limitations: [], scope: 'local', id: 12 }] }
    end
    let(:inventory) do
      lambda do |current:, operation_id:|
        raise 'wrong operation' unless current.call && operation_id == self.operation_id

        snapshot
      end
    end

    before { claim[:technical_question] = 'Which rollback operations can be reused?' }

    it 'considers whole unannotated operations, offers and existing workflows without another model request' do
      cycle.call
      selected = requests.first.dig(:input, :inventory)
      expect(selected).to include(total_records: 3, positive_matches: 3, selected_count: 3, unexamined_count: 0, complete: true)
      expect(selected[:operations]).to eq(snapshot[:operations])
      expect(selected[:offers]).to eq(snapshot[:offers])
      expect(selected[:workflows]).to eq(snapshot[:workflows])
      expect(requests.map { |row| row.dig(:input, :stage) }).to eq(%w[research research research work])
      expect(requests.last.dig(:input, :inventory)).to eq(selected)
      expect(calls.size).to eq(3)
    end

    it 'preserves native free-text screening rather than smuggling a manifest through draft prose' do
      definition = { name: 'release-observation', version: 1, description: 'Compare release fields without executing the proposal',
                     requires: [], settings: {}, relationships: [
                       { name: 'compare-release', trigger: { extension: 'example', runner: 'records', function: 'observe' },
                         action: { extension: 'example', runner: 'fields', function: 'compare' },
                         transformation: { fields: '$.results.fields' }, delay: 0, allow_new_chains: false }
                     ] }
      request[:input][:approach] = 'draft'
      plan[:criteria] = ['Propose a native manifest only; incompatible field units disqualify the pairing.']
      draft[:body] = Legion::JSON.dump(definition)
      cycle.call
      expect(steps.first).to eq(success: false, reason: :invalid_output)
      expect(calls.size).to eq(3)
    end

    it 'discards a changed catalog after the existing decision without a tool or replacement paid request' do
      allow(next_choice).to receive(:call) do
        snapshot[:catalog_revision] = 'catalog-five'
        choices.shift
      end
      expect(cycle.call).to eq({})
      expect(requests.size).to eq(1)
      expect(calls).to be_empty
      expect(steps).to be_empty
    end
  end

  it 'retains supplied source identity and refuses a mismatching exact content digest' do
    payloads[apollo][:entries] = [{ id: 'éditeur-é:1', content: 'Replay the old consumer first.', source_agent: 'éditeur-é', revision: 'rév-2' }]
    cycle.call
    receipt = steps.first[:research].find { |row| row[:tool] == apollo }[:sources].first
    expect(receipt).to include(id: 'éditeur-é:1', source_agent: 'éditeur-é', revision: 'rév-2', digest: Digest::SHA256.hexdigest('Replay the old consumer first.'))
    expect(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.reference_valid?(source: receipt)).to be true
    rows = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.collect(
      tool: apollo, result: { success: true, entries: [payloads[apollo][:entries].first.merge(digest: 'f' * 64)] },
      limits: { max_items: 4 }, remaining: 4096
    )
    expect(rows).to eq([])
    invalid = payloads[apollo][:entries].first.merge(id: "\xFF".b)
    expect(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.collect(
             tool: apollo, result: { success: true, entries: [invalid] }, limits: { max_items: 4 }, remaining: 4096
           )).to eq([])
  end
end
