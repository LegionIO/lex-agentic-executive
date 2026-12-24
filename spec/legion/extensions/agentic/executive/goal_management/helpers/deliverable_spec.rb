# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_request'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable do
  let(:request) { Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest }
  let(:product) { { format: 'checklist', criteria: ['Reusable after restart'] } }
  let(:source) { { scope: 'item', source: 'the two guides', references: %w[records.md inspection.md] } }
  let(:need) { { kind: 'need', topic: 'Transfer records', value: 'Compare transfer records', deliverable_requirement: product, evidence_requirement: source } }
  let(:plan) do
    { objective: 'Inspect transfer records', benefit: 'Avoid missing receipts', steps: ['Review the result'], criteria: ['Check for duplicate transfers'] }
  end
  let(:step) { { stage: 'work', need: need, approach: product[:format], plan: plan } }
  let(:lease) { request.build(step: step) }
  let(:scoped) { request.with_sources(request: lease) }
  let(:schema) { described_class.item_schema(schema: scoped[:schema]) }
  let(:row) { { check: 'Check the original receipt.', pass_condition: 'Exactly one result matches.', source_quote: 'Record one result per transfer.' } }
  let(:title) { 'Transfer checklist' }

  def unpack(data)
    described_class.unpack_items(data: data, schema: schema)
  end

  it 'keeps the claim and stored contract unchanged and binds ordered fields only on the model request' do
    before = Legion::JSON.dump(lease)
    expect(lease[:schema][:required]).to eq(%w[title checks pass_conditions])
    expect(schema[:required]).to eq(%w[title items])
    expect(schema[:properties].keys).to eq(%i[title items])
    expect(schema.dig(:properties, :items, :maxItems)).to eq(lease.dig(:schema, :properties, :checks, :maxItems))
    expect(schema.dig(:properties, :items, :items)).to include(type: 'object', required: %w[check pass_condition source_quote], additionalProperties: false)
    expect(Legion::JSON.dump(lease)).to eq(before)
    expect(lease[:input]).to eq(step)
    expect(unpack(title: title, items: [row])).to eq(
      title: title, checks: [row[:check]], pass_conditions: [row[:pass_condition]], source_quotes: [row[:source_quote]]
    )
  end

  it 'rejects mixed shapes, inventing extra fields, missing values, unknown objects and oversized arrays' do
    cap = schema.dig(:properties, :items, :maxItems)
    max = schema.dig(:properties, :items, :items, :properties, :source_quote, :maxLength)
    invalid = [nil, {}, [], row.values, row.except(:source_quote), row.merge(source_quote: nil), row.merge(source_id: 8),
               row.merge(source_quote: ['a document']), row.merge(pass_condition: ''), row.merge(check: false), row.merge(source_quote: 'ñ' * (max + 1))]
    invalid.each { |item| expect(unpack(title: title, items: [item])).to be_nil }
    expect(unpack(title: title, items: [])).to be_nil
    expect(unpack(title: title, items: [row] * (cap + 1))).to be_nil
    expect(unpack(title: title, items: [row], source_quotes: [row[:source_quote]])).to be_nil
    expect(unpack(title: title, checks: ['Review the record'], pass_conditions: ['Recorded'], source_quotes: ['the passage'])).to be_nil
  end

  it 'requires both the checklist format and an item-scoped source obligation' do
    expect(described_class.item_work?(need: need)).to be(true)
    expect(described_class.item_work?(need: need.except(:deliverable_requirement))).to be(false)
    expect(described_class.item_work?(need: need.except(:evidence_requirement))).to be(false)
    expect(described_class.item_work?(need: need.merge(evidence_requirement: source.merge(scope: 'work')))).to be(false)
    %w[comparison draft diagnostic_questions].each do |format|
      expect(described_class.item_work?(need: need.merge(deliverable_requirement: product.merge(format: format)))).to be(false)
    end
  end

  it 'keeps work-level documents on the original response schema' do
    work = step.merge(need: need.merge(evidence_requirement: source.merge(scope: 'work')))
    claim = request.with_sources(request: request.build(step: work))
    expect(claim[:schema][:required]).to eq(%w[title checks pass_conditions source_quotes])
    expect(claim[:system]).to include('equally sized arrays', 'Write source_quotes')
  end

  it 'leaves unknown governing rules unresolved even for an older pending plan correction' do
    guidance = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence
    pending = step.except(:plan).merge(stage: 'plan', revision_note: guidance::PRIOR_BOUND_REVISION)
    generated = request.build(step: pending)
    expect(generated[:input][:revision_note]).to eq(guidance::BOUND_REVISION)
    expect(pending[:revision_note]).to eq(guidance::PRIOR_BOUND_REVISION)
    whole = Legion::JSON.dump(generated)
    expect(whole).not_to include('name the specification')
    expect(whole).to include('When the governing', 'leave it open')
  end
end
