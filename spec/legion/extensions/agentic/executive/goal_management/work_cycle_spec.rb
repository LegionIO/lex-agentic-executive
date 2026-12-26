# frozen_string_literal: true

require 'spec_helper'
require 'monitor'
require 'legion/extensions/agentic/executive/goal_management/work_cycle'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle do
  let(:lock) { Monitor.new }
  let(:state) { { ready: true, revision: 'v1', owner: 'owner', current: true } }
  let(:mind) { double('local mind') }
  let(:request) do
    Legion::Extensions::Agentic::Executive::GoalManagement.pursuit_request(
      step: { stage: 'plan', need: { kind: 'need', topic: 'local only', value: 'Review the sample.' }, approach: 'draft' }
    )
  end
  let(:claim) { { owner: 'owner', request: request } }
  let(:stage) { { status: :planned, stage: 'plan' } }
  let(:calls) { [] }
  let(:model) do
    lambda do |request:, **|
      raise 'provider under write lock' if lock.mon_owned?

      calls << request
      state[:during]&.call
      { success: true, data: { objective: 'Review a small sample.', benefit: 'Find missing entries.',
                               steps: ['Compare the first two entries.'], criteria: ['Each entry has a date.'] } }
    end
  end
  let(:cycle) do
    Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle.new(
      mind: mind, lock: lock, ready: -> { state[:ready] }, revision: -> { state[:revision] },
      owner: ->(owner:) { owner == state[:owner] }, ask: model
    )
  end

  before do
    allow(mind).to receive(:prepare_next)
    allow(mind).to receive(:reserve_work) do |&authorized|
      raise 'unprotected reservation' unless lock.mon_owned?

      claim if authorized.call(claim[:owner])
    end
    allow(mind).to receive(:current_work?) { |claim:| state[:current] && claim[:owner] == 'owner' }
    allow(mind).to receive(:finish_work) do |claim:, response:, &permitted|
      raise 'unprotected completion' unless lock.mon_owned?

      state[:before_save]&.call
      stage if claim[:owner] == 'owner' && response[:success] && permitted.call
    end
  end

  it 'runs one leased step outside both transactions and returns a receipt without its payload' do
    expect(cycle.call).to eq(initiative: stage)
    expect(calls).to eq([request])
    expect(mind).to have_received(:reserve_work).once
    expect(mind).to have_received(:current_work?).twice
    expect(mind).to have_received(:finish_work).once
    expect(cycle.inspect).not_to include('local only')
  end

  describe 'authorization after the final scheduled lease lookup' do
    let(:operation) { { id: 'a' * 64, kind: 'initiative', key: 'global', owner: 'owner', generation: 'first' } }
    let(:scheduled) do
      described_class.new(
        mind: mind, operation: operation, ready: -> { state[:ready] }, revision: -> { state.fetch(:revision) },
        owner: ->(owner:) { owner == state[:owner] }, ask: model
      )
    end

    before do
      allow(mind).to receive(:reserve_work).with(operation: operation) do |&authorized|
        claim if authorized.call('owner')
      end
    end

    {
      'an active stop'           => [{ revision: nil }, :policy_changed],
      'a stop and release'       => [{ revision: 'v2' }, :policy_changed],
      'a revoked owner'          => [{ owner: 'another' }, :owner_revoked],
      'a retired host operation' => [{ ready: false }, :host_not_ready]
    }.each do |change, (updates, reason)|
      it "rejects #{change} while reading the claim, before calling the provider" do
        allow(mind).to receive(:current_work?) do |claim:|
          expect(claim[:policy]).to eq('v1')
          state.merge!(updates)
          true
        end
        expect(scheduled.log).to receive(:debug) { |&message| expect(message.call).to include('action=claim status=stale', "reason=#{reason}") }
        expect(scheduled.call).to eq({})
        expect(calls).to be_empty
        expect(mind).not_to have_received(:finish_work)
      end
    end

    it 'propagates an error reading the final policy without dispatching or committing' do
      allow(mind).to receive(:current_work?) do
        state.delete(:revision)
        true
      end
      expect { scheduled.call }.to raise_error(KeyError, /revision/)
      expect(calls).to be_empty
      expect(mind).not_to have_received(:finish_work)
    end
  end

  it 'uses the scheduled operation without a host lock and rejects a revoked completion' do
    operation = { id: 'a' * 64, kind: 'initiative', key: 'global', owner: 'owner', generation: 'first' }
    scheduled = described_class.new(
      mind: mind, operation: operation, ready: -> { state[:ready] }, revision: -> { state[:revision] },
      owner: ->(owner:) { owner == state[:owner] }, ask: model
    )
    allow(mind).to receive(:reserve_work).with(operation: operation) do |&authorized|
      claim if authorized.call('owner')
    end
    allow(mind).to receive(:finish_work) do |&permitted|
      state[:before_save]&.call
      stage if permitted.call
    end
    expect(scheduled.call).to eq(initiative: stage)
    state[:before_save] = -> { state[:ready] = false }
    expect(scheduled.call).to eq({})
    expect(calls).to eq([request, request])
  end

  it 'checks scheduled evidence inside the same writer that prepares the project' do
    expect(described_class.log).to receive(:debug) { |&message| expect(message.call).to include('action=prepare', 'reason=eligibility_changed') }
    operation = { id: 'a' * 64, kind: 'preparation', key: 'global', owner: 'owner', generation: 'first' }
    project = { key: 'global', pending: true, goal_operation: operation.slice(:id, :kind).merge(status: 'running') }
    snapshot = { contexts: [project] }
    store = double('private writer')
    expect(store).to receive(:finish_work).with(owner: 'owner', generation: 'first').and_yield(snapshot)
    eligible = ->(state:, context:) { !(state.equal?(snapshot) && context.equal?(project)) }
    forbidden = ->(**) { raise 'cannot prepare a corrected project' }
    result = described_class.prepare_next(store: store, agenda: forbidden, render: forbidden, operation: operation.merge(eligible: eligible))
    expect(result).to be_nil
    expect(project[:pending]).to be(true)
  end

  it 'avoids reservation while a signal is waiting' do
    state[:ready] = false
    expect(cycle.call).to eq({})
    expect(mind).not_to have_received(:prepare_next)
    expect(mind).not_to have_received(:reserve_work)
  end

  it 'performs local preparation without dispatching during memory audit or disabled reasoning' do
    allow(mind).to receive(:prepare_next).and_return(status: :prepared)
    expect(cycle.call(prepare_only: true)).to eq(preparation: { status: :prepared })
    state[:revision] = nil
    expect(cycle.call).to eq(preparation: { status: :prepared })
    expect(mind).not_to have_received(:reserve_work)
    expect(calls).to be_empty
  end

  it 'never attaches a second owner’s claim or deferral to a completed preparation' do
    allow(mind).to receive(:prepare_next).and_return(status: :prepared)
    expect(cycle.call).to eq(preparation: { status: :prepared })
    expect(mind).not_to have_received(:reserve_work)
    expect(calls).to be_empty
  end

  it 'validates a bounded private operation against its own stage without accepting task payloads' do
    operation = { id: 'a' * 64, kind: 'check', status: 'checked', at: 55, sequence: 1, task_id: 7 }
    validate = ->(row) { described_class.valid_operation?(context: { goal_operation: row }) }
    expect(described_class.valid_operation?(context: {})).to be(true)
    expect(validate.call(operation)).to be(true)
    [{ kind: 'initiative' }, { stage: 'plan' }, { status: 'ready' }, { id: 'other' }, { sequence: -1 }, { body: 'private' },
     { task_id: 'client' }].each do |override|
      expect(validate.call(operation.merge(override))).to be(false)
    end
  end

  it 'refuses to dispatch for an inaccessible owner or outdated claim' do
    state[:owner] = 'other'
    cycle.call
    state.merge!(owner: 'owner', current: false)
    cycle.call
    expect(calls).to be_empty
    expect(mind).not_to have_received(:finish_work)
  end

  it 'discards an in-flight result on changed consent, lease or policy' do
    events = []
    allow(cycle.log).to receive(:debug) { |&message| events << message.call }
    { owner: 'other', current: false, revision: 'v2' }.each do |key, value|
      original = state[key]
      state[:during] = -> { state[key] = value }
      expect(cycle.call).not_to have_key(:initiative)
      state[key] = original
    end
    expect(calls.size).to eq(3)
    expect(mind).not_to have_received(:finish_work)
    expect(events).to include(a_string_including('reason=owner_revoked'), a_string_including('reason=policy_changed'))
  end

  it 'keeps the exact failure for the scheduler but excludes untrusted model output and reasons from logging' do
    events = []
    allow(described_class.log).to receive(:debug) { |&message| events << message.call }
    allow(described_class.log).to receive(:warn) { |message| events << message }
    error = { success: false, reason: 'private error' }
    expect(described_class.perform(claim: claim, ask: ->(**) { error })).to eq(error)
    expect(described_class.perform(claim: claim, ask: ->(**) { { success: true, data: { body: 'private body' } } })).to include(reason: :invalid_output)
    expect(described_class.perform(claim: claim, ask: model)).to include(success: true)
    expect(events).to include(a_string_including('reason=provider_error elapsed_ms='), a_string_including('reason=invalid_output elapsed_ms='),
                              a_string_including('status=validated elapsed_ms='))
    expect(events.join).not_to include('private', 'local only', 'Review a small sample')
  end

  it 'checks the policy again in the completion transaction' do
    state[:before_save] = -> { state[:revision] = 'v2' }
    expect(cycle.call).not_to have_key(:initiative)
    expect(mind).to have_received(:finish_work).once
  end

  it 'does not credit a provider exception as completed work' do
    state[:during] = -> { raise ArgumentError, 'bad keyword' }
    expect { cycle.call }.to raise_error(ArgumentError, 'bad keyword')
    expect(mind).not_to have_received(:finish_work)
  end

  it 'selects one highest-priority pending check, then skips prepared items' do
    rows = [1, 2].map { |i| { id: i, priority: i, status: 'active', domain: 'docs', focus: 'sources' } }
    context = { prepared: [], pending: true }
    agenda = double('agenda', review: { goals: rows })
    allow(agenda).to receive(:decide).with(task: 'docs').and_return({ focus: 'sources' })
    render = ->(goal:, decision:) { { goal_id: goal[:id], focus: decision[:focus] } }
    expect(Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle.prepare(context: context, agenda: agenda, render: render)).to include(goal_id: 2)
    expect(context[:pending]).to be(true)
    expect(Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle.prepare(context: context, agenda: agenda, render: render)).to include(goal_id: 1)
    expect(context[:pending]).to be(false)
    expect(Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle.prepare(context: context, agenda: agenda, render: render)).to be_nil
    expect(context[:prepared].size).to eq(2)
  end

  it 'resolves a private check in the pending owner and project without consuming its durable marker' do
    pending = { id: 'draft', goal_id: 'local goal', revision: 2, focus: 'upgrade' }
    project = { key: 'scope', pending: true, pending_release_check: pending, prepared: [] }
    snapshot = { owner: 'local owner', generation: 'relationship', contexts: [{ key: 'other', pending: false }, project] }
    store = double('scoped owner storage')
    expect(store).to receive(:prepare_next).and_yield(snapshot)
    forbidden = ->(**) { raise 'unexpected preparation' }
    receipt = described_class.prepare_next(store: store, agenda: forbidden, render: forbidden)
    expect(receipt).to eq(release_check: { owner: 'local owner', generation: 'relationship', context_key: 'scope', proposal: pending })
    expect(project).to include(pending: true, pending_release_check: pending, prepared: [])
  end
end
