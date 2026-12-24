# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/agentic/executive/goal_management/helpers/source_evidence'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence do
  let(:requirement) { { source: 'las normas del taller', references: ['Taller.md'], scope: 'item' } }
  let(:limits) { Legion::Extensions::Agentic::Executive.settings[:goal_management][:prompt] }
  let(:quote) { 'Verifique la presión y el caudal.' }
  let(:prefix) { "Sección uno 🍃\n" }
  let(:content) { "#{prefix}#{quote}\nUna nota que no debe llegar a la revisión." }
  let(:source) do
    { id: SecureRandom.uuid, source_label: 'Taller.md', digest: Digest::SHA256.hexdigest(content),
      document_id: '6' * 64, revision: '5' * 64 }
  end
  let(:draft) { { title: 'Control de calidad', body: 'Pruebe el caudal antes de comenzar.', source_quotes: [quote] } }
  let(:documents) { [source.merge(content: content)] }
  let(:cited) { described_class.cite(data: draft, documents: documents, requirement: requirement, limits: limits) }
  let(:spans) { cited.fetch(:source_spans) }

  it 'records exact byte ranges after multibyte text and rereads only the requested passage' do
    expect(spans).to eq([{ id: source[:id], offset: prefix.bytesize, length: quote.bytesize, digest: Digest::SHA256.hexdigest(quote) }])
    passage = described_class.passages(texts: [quote], spans: spans, sources: [source], maximum: limits[:list_item_characters])
    expect(passage).to eq([{ id: source[:id], source_label: 'Taller.md', excerpt: quote }])
    expect(Legion::JSON.dump(cited)).not_to include(quote, prefix, 'Una nota')
  end

  it 'rejects incomplete, substituted, extra and oversized passages' do
    [nil, [], [quote, quote], [quote.sub('caudal', 'causaa')], ['']].each do |texts|
      expect(described_class.passages(texts: texts, spans: spans, sources: [source], maximum: 200)).to be_nil
    end
    expect(described_class.passages(texts: [quote], spans: spans, sources: [source], maximum: 12)).to be_nil
    [{ offset: -1 }, { length: 2**63 }, { id: 17 }, { excerpt: quote }, { digest: 'z' * 64 }].each do |invalid|
      expect(described_class.valid_spans?(spans: [spans.first.merge(invalid)], sources: [source])).to be(false)
    end
  end

  it 'cannot attribute a quotation to two distinct eligible passages or silently omit an item' do
    duplicate = documents.first.merge(id: 27)
    expect(described_class.cite(data: draft, documents: documents + [duplicate], requirement: requirement, limits: limits)).to be_nil
    extra = draft.merge(body: "#{draft[:body]}\nSegundo control sin respaldo.")
    expect(described_class.cite(data: extra, documents: documents, requirement: requirement, limits: limits)).to be_nil
  end

  it 'admits only the exact display form on an item citation' do
    marked = requirement.merge(display: 'verbatim')
    expect(described_class.valid_requirement?(requirement: marked)).to be(true)
    [marked.merge(scope: 'work'), marked.merge(display: true), marked.merge(display: nil), marked.merge(read: true)].each do |invalid|
      expect(described_class.valid_requirement?(requirement: invalid)).to be(false)
    end
  end

  it 'limits the marker to the current bounded label contract' do
    expect(described_class.valid_requirement?(requirement: requirement)).to be(true)
    expect(described_class.valid_requirement?(requirement: requirement.merge(references: []))).to be(true)
    invalid = [{ scope: 'account' }, { source: ' ' }, { references: ['a.md', 'A.md'] }, { references: ['../Taller.md'] },
               { source: 'a' * 121 }, { references: ['é' * 33] }, { references: (1..7).map(&:to_s) }, { user_id: 40 }]
    invalid.each do |change|
      expect(described_class.valid_requirement?(requirement: requirement.merge(change))).to be(false)
    end
  end
end
