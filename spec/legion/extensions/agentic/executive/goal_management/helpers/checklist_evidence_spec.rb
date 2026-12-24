# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/checklist_evidence'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence do
  let(:need) { { topic: 'Overnight handoff', value: 'Check the next delivery', deliverable_requirement: { format: 'checklist', criteria: [] } } }

  def supported?(action: 'Inspect the handoff', condition: 'Parent and child records match.', title: 'Delivery check')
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
