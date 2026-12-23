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
  let(:cycle) do
    described_class.new(
      mind: mind, ready: -> { live[:ready] }, owner: ->(owner:) { owner == live[:owner] },
      revision: -> { live[:revision] }, ask: ask, research: grant, operation: operation
    )
  end

  before do
    stub_const('Legion::Extensions::Llm::Plexus', Module.new { def self.default_settings = { tool_choice: :auto } })
    allow(mind).to receive(:reserve_work).with(operation: operation) { |&permitted| claim if permitted.call(owner) }
    allow(mind).to receive(:current_work?) { |claim:| live[:current] && claim[:owner] == owner }
    allow(mind).to receive(:finish_work) do |claim:, response:, &permitted|
      raise 'stale or modified claim' unless claim[:request] == request && permitted.call

      steps << response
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
  end

  it 'returns a provider timeout to the idle budget without immediately starting another model request' do
    expect(ask).to receive(:call).once.with(request: hash_including(input: hash_including(stage: 'research')))
                                 .and_return(success: false, reason: :timeout, raw: 'discard')
    cycle.call
    expect(steps).to eq([{ success: false, reason: :timeout }])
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

  it 'keeps a failed lookup, an acknowledgement and an unfinished review out of evidence' do
    payloads[notes] = { success: false, sources: [{ id: 1, content: 'invalid' }] }
    payloads[apollo] = { action: 'query', entries: [{ id: 1, content: 'invalid' }] }
    payloads[review][:status] = 'requested'
    cycle.call
    expect(steps).to eq([{ success: true, data: draft }])
    expect(requests.drop(1).map { |row| row[:input][:observation][:status] }.uniq).to eq(['no_evidence'])
    expect(Legion::JSON.dump(requests)).not_to include('invalid')
  end

  it 'discards evidence and skips drafting when live MCP authorization changes' do
    live[:during_tool] = ->(_packet) { names.delete(notes) }
    expect(cycle.call).to eq({})
    expect(calls.size).to eq(1)
    expect(requests.size).to eq(1)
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
    policy[:research] = { plexus_turns: 0 }
    expect { cycle.call }.to raise_error(ArgumentError, /plexus_turns/)
    policy[:research] = { tools: ['legion.run_task'] }
    expect { cycle.call }.to raise_error(ArgumentError, /tools/)
    expect(calls).to be_empty
    expect(requests).to be_empty
  end
end
