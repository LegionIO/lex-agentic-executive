# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/agentic/executive/goal_management/release_check'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::ReleaseCheck do
  let(:trial) do
    { required: %w[queue priority timeout], fixture: { queue: 'example' }, contract: %w[queue timeout],
      observed: { queue: 'other', active: false } }
  end
  let(:document) { { task: 'release_review', focus: 'rollback', trials: [trial] } }

  it 'identifies prior observations without running the comparison or counting a partial overlap twice' do
    known = described_class.observation_ids(document: document, focus: 'rollback')
    expect(known).to match([a_string_matching(/\A[0-9a-f]{64}\z/)])
    fresh = trial.merge(observed: { queue: 'active', priority: 1 })
    repeated = trial.merge(required: trial[:required].reverse, fixture: { timeout: 50 }, observed: { queue: 'updated' })
    changed = document.merge(trials: [fresh, repeated])
    expected = described_class.measure(document: changed, focus: 'rollback').map { |entry| entry[:observation_id] }.uniq
    expect(described_class).not_to receive(:measure)
    ids = described_class.observation_ids(document: changed, focus: 'rollback')
    expect(ids).to eq(expected)
    expect(ids & known).to eq(known)
    expect(ids - known).to eq([ids.first])
    expect(described_class.observation_ids(document: document.merge(trials: [trial, repeated]), focus: 'rollback')).to be_empty
    expect(described_class.observation_ids(document: changed, focus: 'upgrade')).to be_empty
    expect(described_class.observation_ids(document: nil, focus: 'rollback')).to be_empty
  end

  it 'grades the complete missing field set rather than merely the first failing lookup' do
    expect(described_class.log).to receive(:debug) do |&message|
      expect(message.call).to match(/\A\[executive\] action=measure comparisons=2 elapsed_ms=\d+\.\d+\z/)
    end
    results = described_class.measure(document: document, focus: 'rollback')
    expect(results).to match([
                               hash_including(method: 'fixture_replay', success: true),
                               hash_including(method: 'contract_diff', success: false)
                             ])
    expect(results.map { |result| result.fetch(:observation_id) }.uniq.size).to eq(1)
    expect(results).to all(include(source: 'verified', verified: true))
    expect(results).to all(be_frozen)
    expect(Legion::JSON.dump(results)).not_to include('example', 'queue', 'priority', 'timeout')
  end

  it 'uses the selected strategy first and measures the same observation independently with its alternative' do
    trial[:observed] = { queue: false, timeout: nil }
    results = described_class.measure(document: document, focus: 'rollback', preferred: 'contract_diff')
    expect(results.map { |result| result.values_at(:method, :success) }).to eq([['contract_diff', true], ['fixture_replay', false]])
    expect(described_class.measure(document: document, focus: 'rollback', preferred: 'run')).to be_empty
  end

  it 'rejects a duplicate observation even after reordering fields, predictions and changing unrelated values' do
    expect(described_class.log).to receive(:warn).with('[executive] action=measure status=rejected reason=invalid_document')
    document[:trials] << trial.merge(required: trial[:required].reverse, fixture: { timeout: 1 }, observed: { queue: 'changed' })
    expect(described_class.measure(document: document, focus: 'rollback')).to be_empty
  end

  it 'accepts only explicit matching release checks with one to 64 independent observations' do
    wrong = [document.merge(task: 'debugging'), document.merge(focus: 'upgrade'), document.merge(verified: true), document.merge(trials: [])]
    wrong.each { |input| expect(described_class.measure(document: input, focus: 'rollback')).to be_empty }
    expect(described_class.measure(document: document.merge(focus: 'other'), focus: 'other')).to be_empty
    document[:trials] = Array.new(64) { |i| trial.merge(required: ["retry_#{i}"]) }
    expect(described_class.measure(document: document, focus: 'rollback').size).to eq(128)
    document[:trials] << trial
    expect(described_class.measure(document: document, focus: 'rollback')).to be_empty
  end

  it 'does not use claims, empty records, malformed data or instructions as observations' do
    invalid = [{ success: true }, { verified: true }, { observed: nil }, { observed: {} },
               { observed: { queue: ['unbounded'] } }, { fixture: { queue: Float::INFINITY } },
               { contract: %w[name name] }, { contract: ['../secret'] }, { required: ['q' * 65] },
               { required: ['run()'] }, { required: [] }, { fixture: { 'queue' => 'wrong shape' } }]
    invalid.each do |override|
      input = document.merge(trials: [trial.merge(override)])
      expect(described_class.measure(document: input, focus: 'rollback')).to be_empty
    end
  end

  it 'keeps the same observation key after changing either method, while a different observed field set changes the key' do
    key = -> { described_class.measure(document: document, focus: 'rollback').first[:observation_id] }
    original = key.call
    trial.merge!(fixture: { timeout: 50 }, contract: %w[queue], required: trial[:required].reverse)
    expect(key.call).to eq(original)
    trial[:observed][:priority] = 1
    expect(key.call).not_to eq(original)
  end

  it 'predicts stages from answer-free input and decodes version two without references' do
    input = { required: %w[id region owner], fixture_fields: %w[id owner], contract_fields: %w[id region], stages: %w[fixture contract] }
    expect(described_class.predict(input: input, method: 'fixture_replay')).to eq(status: :predicted, method: 'fixture_replay', missing_fields: ['region'])
    expect(described_class.predict(input: input.merge(stages: ['fixture']), method: 'contract_diff')).to include(missing_fields: ['owner'])
    expect(described_class.predict(input: input.merge(fixture_fields: []), method: 'fixture_replay')[:missing_fields]).to eq(%w[id owner region])
    expect(described_class.predict(input: input.merge(required: ['ID']), method: 'fixture_replay')[:missing_fields]).to eq(['ID'])
    trial = input.merge(occurrence_ref: 'occurrence-1', observed_ref: 'observation-1')
    document = { v: 2, task: 'release_review', focus: 'upgrade', trials: [trial] }
    decoded = described_class.prediction_inputs(document: document, focus: 'upgrade')
    expect(decoded).to eq([input])
    expect(decoded.first[:required]).to be_frozen
    expect(Legion::JSON.dump(decoded)).not_to include('occurrence', 'observation')
    expect(described_class.prediction_inputs(document: document.merge(trials: [trial, trial]), focus: 'upgrade')).to eq([])
    expect(described_class.measure(document: document, focus: 'upgrade')).to eq([])
    [{ observed: {} }, { expected: ['region'] }, { 'source' => 'reference' }, { stages: [] }].each do |extra|
      expect(described_class.predict(input: input.merge(extra), method: 'other')).to eq(status: :rejected, reason: :invalid_input)
    end
    expect(described_class.predict(input: input, method: :fixture_replay)).to eq(status: :rejected, reason: :invalid_method)
    descriptors = described_class.operation_descriptors(scope: 'local')
    expect(descriptors.map { |row| row[:provider_key] }).to eq(described_class::METHODS)
    expect(descriptors).to all(include(effects: [], availability: :available, scope: 'local'))
    expect(descriptors.first[:source][:digest]).to eq(Digest::SHA256.file('lib/legion/extensions/agentic/executive/goal_management/release_check.rb').hexdigest)
    expect(descriptors.first[:inputs]).to be_frozen
  end
end
