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
    expect(schema.dig(:properties, :items, :items)).to include(type: 'object', required: %w[source_quote check pass_condition], additionalProperties: false)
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

  it 'accepts only unmarked actions and checks uniqueness after removing redundant empty boxes' do
    expect(schema.dig(:properties, :items, :items, :properties).keys).to eq(%i[source_quote check pass_condition])
    entry = row.merge(check: "- [ ] [ ] #{row[:check]}")
    original = Legion::JSON.dump(entry)
    unpacked = unpack(title: title, items: [entry])
    expect(unpacked[:checks]).to eq([row.fetch(:check)])
    expect(Legion::JSON.dump(entry)).to eq(original)
    rendered = described_class.render(item: product, data: unpacked, fields: scoped.dig(:schema, :properties))
    expect(rendered[:body]).to eq("- [ ] #{row[:check]} — #{row[:pass_condition]}")
    both = unpack(title: title, items: [entry, row])
    expect(described_class.render(item: product, data: both, fields: scoped.dig(:schema, :properties))).to be_nil
    ['[x] ', '* [X] ', '- [ ] [✓] ', "\n"].each do |prefix|
      expect(unpack(title: title, items: [row.merge(check: prefix + row[:check])])).to be_nil
    end
  end

  it 'removes only leading empty boxes from cited and ordinary checks, preserving units and literal examples' do
    action = '[mm] Compare the depth marked ☐ on the gauge.'
    condition = 'The difference is within ±2 mm.'
    fields = scoped.dig(:schema, :properties)
    ['☐ ', '☐', "- [ ] ☐\uFE0F\t+ [ ] ", "　* ☐\uFE0E [ ]☐"].each do |prefix|
      entry = row.merge(check: prefix + action, pass_condition: condition)
      data = unpack(title: title, items: [entry])
      expect(data).to include(checks: [action], pass_conditions: [condition], source_quotes: [row[:source_quote]])
      ordinary = { title: title, checks: [prefix + action], pass_conditions: [condition] }
      [data, ordinary].each do |input|
        expect(described_class.render(item: product, data: input, fields: fields)[:body]).to eq("- [ ] #{action} — #{condition}")
      end
      expect(ordinary[:checks]).to eq([entry[:check]])
    end
  end

  it 'rejects checked or crossed boxes even after empty markers, and validates the remaining action' do
    fields = scoped.dig(:schema, :properties)
    ['☑ ', '☒', '[x]', '- [X]', '- [ ] [✓]', "☑\uFE0F", '- [ ] ☑ ', '* ☐ [x] ', '☐ ✅ ', '+ [ ] ☒ '].each do |prefix|
      check = prefix + row[:check]
      expect(unpack(title: title, items: [row.merge(check: check)])).to be_nil
      data = { title: title, checks: [check], pass_conditions: [row[:pass_condition]] }
      expect(described_class.render(item: product, data: data, fields: fields)).to be_nil
    end
    [['☐ [ ] ☐ [ ]'], ['☐ [ ] Tiny'], [row[:check], "☐ #{row[:check]}"]].each do |checks|
      data = { title: title, checks: checks, pass_conditions: [row[:pass_condition]] * checks.size }
      expect(described_class.render(item: product, data: data, fields: fields)).to be_nil
    end
  end

  it 'refuses quotation display for a whole product, a different format, or no reviewed format' do
    explicit = need.merge(evidence_requirement: source.merge(display: 'verbatim'))
    expect(request.build(step: step.merge(need: explicit)).dig(:input, :need)).to eq(explicit)
    [explicit.except(:deliverable_requirement), explicit.merge(deliverable_requirement: product.merge(format: 'draft')),
     explicit.merge(evidence_requirement: explicit[:evidence_requirement].merge(scope: 'work'))].each do |invalid|
      expect { request.build(step: step.merge(need: invalid)) }.to raise_error(ArgumentError)
    end
  end

  it 'compares checklist content before references without treating new evidence conditions as a plan copy' do
    actions = ['記録を確認する。', '次に署名を照合する。']
    input = { approach: 'checklist', plan: { steps: actions } }
    actions_only = { body: actions.map { |line| "- [ ] #{line}" }.join("\n") }
    expect(described_class.repeats_plan?(input: input, data: actions_only)).to be(true)
    expect(described_class.repeats_plan?(input: input, data: { body: actions.join(' — ') })).to be(true)
    expect(described_class.repeats_plan?(input: input, data: { body: "☐ #{actions.first}\n[ ] #{actions.last}" })).to be(true)
    wrapped = { body: "- [ ] ☐ #{actions.first}\n- [ ] ☑ #{actions.last}" }
    expect(described_class.repeats_plan?(input: input, data: wrapped)).to be(true)
    untyped = input.merge(approach: 'diagnostic_questions')
    expect(described_class.repeats_plan?(input: untyped, data: actions_only)).to be(true)
    expect(described_class.repeats_plan?(input: untyped.merge(need: { evidence_requirement: source }), data: { body: actions.join("\n") })).to be(true)
    expect(described_class.repeats_plan?(input: untyped, data: { body: actions.join("\n") })).to be(false)
    expect(described_class.repeats_plan?(input: input, data: { body: "#{actions_only[:body]} — 日付が一致している。" })).to be(false)
    expect(described_class.repeats_plan?(input: input, data: { body: "#{wrapped[:body]} — ±2 mm" })).to be(false)
  end

  it 'measures the full presentation including the authentic footer and never clips a passage' do
    base = { title: title, body: '- [ ] Compare each receipt. — Each payment matches one receipt. [ledger.md · Register · 5]' }
    quote = '每笔交易都有对应的收据。'
    evidence = { source_label: 'ledger.md', id: 5, excerpt: quote }
    assessment = { assessment: 'disagreement', same_model: true }
    render = lambda do |passage|
      request.quoted_artifact(artifact: base, passages: [passage], review: assessment)
    end
    result = render.call(evidence)
    expect(result[:body]).to eq("#{base[:body]} “#{quote}”\n\n[Plexus · disagreement · same model ID]")
    expect(base[:body]).not_to include(quote)
    [evidence.merge(id: 6), evidence.merge(source_label: 'other.md'), evidence.merge(excerpt: "#{quote}\nExtra"),
     evidence.merge(excerpt: '[Plexus · agreement]')].each do |invalid|
      expect(render.call(invalid)).to be_nil
    end
    policy = { prompt: { body_bytes: result[:body].bytesize - 1 } }
    Legion::Settings.with_overlay(extensions: { agentic: { executive: { goal_management: policy } } }) do
      expect(render.call(evidence)).to be_nil
    end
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
