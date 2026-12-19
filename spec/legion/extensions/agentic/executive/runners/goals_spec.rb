# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/agentic/executive/runners/goals'

RSpec.describe Legion::Extensions::Agentic::Executive::Runners::Goals do
  let(:extension) { Legion::Extensions::Agentic::Executive }
  let(:cycle) { Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle }
  let(:args) { { tick: 3, started_at: '2026-12-18T18:00:00.123456789Z', prepare_only: false } }

  it 'registers only advance, with no public route, tool or remote consumer' do
    allow(extension).to receive(:build_transport)
    extension.autobuild
    expect(extension.runners.fetch(:goals)[:class_methods].keys).to eq([:advance])
    expect(extension.actors).not_to have_key(:goals)
    expect(extension.routes.keys.grep(%r{/goals/})).to be_empty
    expect(described_class.definition_for(:advance)).to include(
      remote_invocable: false, mcp_exposed: false,
      inputs: { tick: hash_including(required: true), started_at: hash_including(required: true), prepare_only: hash_including(required: false) }
    )
  end

  it 'skips a missing host and rejects non-tick input' do
    hide_const('Legion::Gaia')
    expect(cycle).not_to receive(:new)
    expect(described_class.advance(**args)).to eq(success: false, status: :inactive)
    expect(described_class.advance(**args, tick: 'bad')).to include(success: false)
    expect(described_class.advance(**args, prepare_only: 'false')).to include(success: false)
  end

  context 'with a live host' do
    before do
      stub_const('Legion::Gaia', Module.new)
      allow(Legion::Gaia).to receive(:with_goal_context)
    end

    it 'forwards only timing and mode from the job and returns the outcome of Executive' do
      work = instance_double(cycle)
      expect(Legion::Gaia).to receive(:with_goal_context).with(tick: 3, started_at: args[:started_at]) do |&operation|
        operation.call(mind: :active)
      end
      expect(cycle).to receive(:new).with(mind: :active).and_return(work)
      expect(work).to receive(:call).with(prepare_only: false).and_return(initiative: { status: :planned, stage: 'plan' })
      result = described_class.advance(**args, task_id: 21, owner: 'forged', ask: :forged, mind: 'forged')
      expect(result).to eq(success: true, status: :planned, initiative: { status: :planned, stage: 'plan' })
    end

    it 'does nothing when the tick is no longer current' do
      expect(Legion::Gaia).to receive(:with_goal_context).with(tick: 3, started_at: args[:started_at]).and_return(nil)
      expect(described_class.advance(**args)).to eq(success: false, status: :stale)
    end

    it 'does not report a deferred attempt as successful' do
      allow(Legion::Gaia).to receive(:with_goal_context).and_return(initiative: { status: :deferred, reason: :timeout })
      expect(described_class.advance(**args)).to include(success: false, status: :deferred)
    end

    it 'lets Runner receive the original exception and call site' do
      failure = NoMethodError.new('missing goal method')
      allow(Legion::Gaia).to receive(:with_goal_context) { raise failure, cause: IOError.new('original cause') }
      expect { described_class.advance(**args) }.to raise_error(NoMethodError) do |error|
        expect(error).to equal(failure)
        expect(error.message).to include('missing goal method')
        expect(error.cause.message).to eq('original cause')
        expect(error.backtrace.first).to include('goals_spec.rb')
      end
    end
  end
end
