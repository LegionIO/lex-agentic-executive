# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/checklist_evidence'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_request'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence do
  let(:need) { { topic: 'Overnight handoff', value: 'Check the next delivery', deliverable_requirement: { format: 'checklist', criteria: [] } } }

  def supported?(action: 'Inspect the handoff', condition: 'Parent and child records match.', title: 'Delivery check', **)
    artifact = { title: title, body: "- [ ] #{action} — #{condition}" }
    described_class.supported?(need: need, artifact: artifact)
  end

  it 'allows proposed quantities and generic conditions in the language of the request' do
    expect(supported?(action: 'Compare 2 sample deliveries.')).to be(true)
    expect(supported?(action: 'Reserva 10 minutos para descansar.', condition: 'El descanso está registrado.')).to be(true)
    expect(supported?(action: 'Select a pair of receipts.', condition: 'Each arrival is within its configured window.')).to be(true)
  end

  it 'requires working addresses, literal commands, paths and program identifiers to come from the reviewed inputs' do
    ['relay.example.invalid:6789', '/example/queue', 'item_result', 'https://example.invalid/activity', '`sample status`'].each do |value|
      expect(supported?(action: "Inspect #{value}")).to be(false)
      expect(supported?(condition: "The record reads #{value}.")).to be(false)
      expect(supported?(title: "Inspect #{value}")).to be(false)
    end
  end

  it 'requires the whole quantity and unit rather than a numeric substring' do
    need[:deliverable_requirement][:criteria] << 'Within 147 minutes and at most 5.5 seconds.'
    expect(supported?(condition: 'Delivery finishes within 147 minutes.')).to be(true)
    expect(supported?(condition: 'Delivery finishes within 47 minutes.')).to be(false)
    expect(supported?(condition: 'Delivery finishes within 5.5 seconds.')).to be(true)
    expect(supported?(condition: 'Delivery finishes within 5.5 hours.')).to be(false)
  end

  it 'checks unspaced values and quoted operational output' do
    expect(supported?(condition: '完了は45秒以内です。')).to be(false)
    expect(supported?(condition: '最多45秒完成。')).to be(false)
    expect(supported?(condition: 'State reads “worker ready”.')).to be(false)
    expect(supported?(condition: 'State reads "worker ready".')).to be(false)
    need[:deliverable_requirement][:criteria] << '完了は45秒以内です。'
    expect(supported?(condition: '完了は45秒以内です。')).to be(true)
  end

  it 'keeps the original and bounded correction notes eligible under reduced model output limits' do
    prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
    limits = { detail_characters: 8 }
    [described_class::REVISION, described_class::BOUND_REVISION].each do |note|
      expect(prompt.fits_prompt?(plan: nil, artifact: nil, note: note, limits: limits)).to be(true)
    end
    expect(prompt.fits_prompt?(plan: nil, artifact: nil, note: 'A long model note', limits: limits)).to be(false)
  end

  context 'when a limit first appears in an ordinary draft' do
    let(:plan) { { objective: 'Inspect a delivery.', benefit: 'Spot missing transfers.', steps: ['Read the receipt.'], criteria: ['Identify the destination.'] } }
    let(:proposal) { { title: 'Record inspection', body: 'Read the receipt. Check elapsed time ≤5 seconds.' } }

    it 'reserves correction for a newly invented bound outside the existing evidence paths' do
      expect(described_class.draft_limit?(need: need, plan: plan, artifact: proposal)).to be(true)
      fixed = need.merge(deliverable_requirement: { format: 'checklist', criteria: ['Confirm elapsed time ≤5 seconds.'] })
      expect(described_class.draft_limit?(need: fixed, plan: plan, artifact: proposal)).to be(false)
      %i[evidence_requirement review_requirement].each do |key|
        expect(described_class.draft_limit?(need: need.merge(key => {}), plan: plan, artifact: proposal)).to be(false)
      end
      expect(described_class.draft_limit?(need: need, plan: plan.merge(steps: ['Check elapsed time ≤5 seconds.']), artifact: proposal)).to be(false)
      expect(described_class.draft_limit?(need: need, plan: plan, artifact: proposal.merge(body: '1. Inspect the receipt.'))).to be(false)
    end

    it 'does not retain a missing or empty plan as correction context' do
      [nil, {}, plan.except(:criteria), plan.merge(criteria: nil), plan.merge(criteria: []), plan.merge(criteria: [nil])].each do |value|
        expect(described_class.draft_limit?(need: need, plan: value, artifact: proposal)).to be(false)
      end
    end
  end

  context 'with a free-form product' do
    let(:request) { need.except(:deliverable_requirement) }

    def supplied?(text, evidence: nil, title: 'Comparación', **)
      fact = evidence ? request.merge(value: evidence) : request
      described_class.supported?(need: fact, artifact: { title: title, body: text })
    end

    it 'requires a complete supplied bound independently of language or numbering' do
      ['±2 mm', '±0,25 cm', '+/- 1.5 mm', '< 0,2 V', '≤ 7 kg', '>3.5 s', '>= 4 ms',
       '٥٫٥٪', '2.5%', '12,5 %', '7‰', '3–5 mm', '3.5..4.5 cm', '0,5–1,5 kg', '[2, 3) mm',
       '[2,5; 3,5] cm', '−4–−2 °C', '3%–5%', '≤５％', '±٢٫٥ مم', '±.5 mm', '＜１，５ mm', '幅2–5毫米'].each do |limit|
        expect(supplied?("Tamaño: #{limit}")).to be(false), limit
        expect(supplied?("Tamaño: #{limit}", evidence: "Límite: #{limit}")).to be(true), limit
      end
    end

    it 'keeps sign, direction, units, magnitude and interval endpoints together' do
      expect(supplied?('Tamaño: ±2 mm', evidence: '2 mm')).to be(false)
      expect(supplied?('Tamaño: ±2 mm', evidence: '±2 cm')).to be(false)
      expect(supplied?('Tamaño: ±2 mm', evidence: '±12 mm')).to be(false)
      expect(supplied?('湿度 ≤5%', evidence: '湿度 ≥5%')).to be(false)
      expect(supplied?('幅 2–5 mm', evidence: '幅 2–4 mm')).to be(false)
      expect(supplied?('5%', evidence: '10% and 15%')).to be(false)
      expect(supplied?('Instrucciones', title: 'Valor: ±2 mm')).to be(false)
      expect(supplied?('± 2,5 mm', evidence: '±2,5 mm')).to be(true)
    end

    it 'permits numbered headings, dates, counts and descriptive measurements without an asserted limit' do
      expect(supplied?('1. Color. 2. Tamaño. 3. Criterios de aceptación. 4. Registro.')).to be(true)
      expect(supplied?('1) Inspect 5 samples. 2) Note the size. 3.1 Record the date 2026-12-24.')).to be(true)
      expect(supplied?('١. اللون ٢. المقاس ٣. الملاحظات')).to be(true)
    end

    it 'uses only the authorized passage belonging to the same row' do
      fact = request.merge(evidence_requirement: { source: 'las fichas', scope: 'item', references: %w[azul.md verde.md] })
      draft = { title: 'Fichas', body: "Azul: ±2 mm [azul.md · 1]\nVerde: ≤5% [verde.md · 2]" }
      sources = [{ source_label: 'azul.md', excerpt: 'Azul: ±2 mm.' }, { source_label: 'verde.md', excerpt: 'Verde: ≤5%.' }]
      expect(described_class.supported?(need: fact, artifact: draft, sources: sources)).to be(true)
      sources.first[:excerpt], sources.last[:excerpt] = sources.last[:excerpt], sources.first[:excerpt]
      expect(described_class.supported?(need: fact, artifact: draft, sources: sources)).to be(false)
    end
  end

  it 'does not accept a detached passage as authority for a need without a source binding' do
    artifact = { title: 'Handoff', body: '- [ ] Check the delivery. — The record appears within 47 minutes.' }
    expect(described_class.supported?(need: need, artifact: artifact, sources: [{ excerpt: 'The record appears within 47 minutes.' }])).to be(false)
  end

  it 'keeps literal references case-sensitive and matches whole inputs only' do
    need[:value] = 'Compare the state of item_result with Relay.Status.'
    expect(supported?(action: 'Inspect `item_result`.')).to be(true)
    expect(supported?(action: 'Inspect relay.status.')).to be(false)
    expect(supported?(action: 'Inspect `item`.')).to be(false)
    expect(supported?(action: 'Inspect `item_result.')).to be(false)
  end
end
