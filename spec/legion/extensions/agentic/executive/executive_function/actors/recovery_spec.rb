# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/agentic/executive/executive_function/actors/recovery'

RSpec.describe Legion::Extensions::Agentic::Executive::ExecutiveFunction::Actor::Recovery do
  subject(:actor) { described_class.allocate }

  it 'keeps the existing local statistics target and waits for its first interval' do
    expect(actor.runner_class).to eq(Legion::Extensions::Agentic::Executive::ExecutiveFunction::Runners::ExecutiveFunction)
    expect(actor.runner_function).to eq('executive_function_stats')
    expect(actor.run_now?).to be(false)
    expect(actor.remote_invocable?).to be(false)
    expect(actor.use_runner?).to be(false)
    expect(actor.generate_task?).to be(false)
    expect(actor.check_subtask?).to be(false)
  end

  it 'uses the owning extension settings for each new timer' do
    expect(actor.time).to eq(30)
    overrides = { executive_function: { recovery_seconds: 17 }, flexibility: { tick_seconds: 4 } }
    Legion::Settings.with_overlay(extensions: { agentic: { executive: overrides } }) do
      expect(actor.time).to eq(17)
    end
    expect(actor.time).to eq(30)
  end

  it 'rejects invalid settings before the timer starts' do
    [0, -1, 0.5, '30', nil, false, Float::NAN, Float::INFINITY].each do |seconds|
      Legion::Settings.with_overlay(extensions: { agentic: { executive: { executive_function: { recovery_seconds: seconds } } } }) do
        expect { actor.time }.to raise_error(ArgumentError, /executive_function\.recovery_seconds/)
      end
    end
  end
end
