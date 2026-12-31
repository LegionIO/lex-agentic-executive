# frozen_string_literal: true

require 'legion/json'
require 'legion/extensions/agentic/executive/goal_management/helpers/review_passages'
require 'legion/extensions/agentic/executive/goal_management/helpers/research_review'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ReviewPassages do
  let(:claim) { 'a saved checkpoint proves that the entire scan finished' }
  let(:question) { Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview.question(requirement: { claim: claim }) }
  let(:maximum) { Legion::Extensions::Agentic::Executive.settings.dig(:goal_management, :research, :question_characters) }
  let(:first) { 'A checkpoint records a saved file.' }
  let(:second) { 'A later failure can still stop the entire scan.' }
  let(:records) { [{ source_label: 'Reader.md', content: first }, { source_label: 'Audit.md', content: second }] }

  def packet(rows, size: maximum, **)
    described_class.packet(question: question, claim: claim, documents: rows, limit: size)
  end

  it 'keeps every label, exact source characters and the actual encoded budget' do
    records.first[:content] = "El informe dice \"completo\".\nVerifica cada elemento."
    expected = records.map { |row| row.values_at(:source_label, :content) }
    wire = packet(records).fetch(:question)
    expect(wire).to start_with(question)
    expect(Legion::JSON.load(wire.lines.last)).to eq(expected)
    expect(packet(records, size: wire.length)).to include(question: wire)
    expect(packet(records, size: question.length)).to be_nil
  end

  it 'shares a relevant complete passage within a long document, preserving the qualification' do
    padding = "Unrelated formatting notes #{'x' * maximum}."
    text = "#{padding}\n\n#{first}\n#{second}\n\n#{padding}"
    docs = [{ source_label: 'Reader.md', content: text }]
    result = packet(docs)
    expect(result[:question].length).to be <= maximum
    expect(result[:passages]).to eq([['Reader.md', "#{first}\n#{second}"]])
    expect(result[:question]).not_to include('Unrelated formatting')
  end

  it 'does not invent a sentence ending or omit a required source to fit' do
    records.last[:content] = "A checkpoint #{'x' * maximum}"
    expect(packet(records)).to be_nil
  end

  it 'does not forward an invented explanation or let one reviewer claim a quotation from the other' do
    passages = packet(records).fetch(:passages)
    result = { participants: %w[left right], positions: [{ decision: 'no', evidence: second }, { decision: 'yes', evidence: second }],
               transcript: [{ producer: 'left', content: "Evidence: #{second}" }, { producer: 'right', content: 'An unsupported example.' }] }
    rows = described_class.positions(result: result, passages: passages)
    expect(rows).to eq([{ decision: 'no', support: 'quoted', source_label: 'Audit.md', quote: second },
                        { decision: 'yes', support: 'unresolved' }])
    ambiguous = passages + [['Other.md', second]]
    expect(described_class.positions(result: result, passages: ambiguous)).to all(include(support: 'unresolved'))
    expect(described_class.positions(result: result.except(:positions), passages: passages)).to be_empty
  end
end
