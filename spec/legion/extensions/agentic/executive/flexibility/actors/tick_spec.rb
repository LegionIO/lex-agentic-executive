# frozen_string_literal: true

require 'legion/extensions/agentic/executive/flexibility/actors/tick'

RSpec.describe Legion::Extensions::Agentic::Executive::Flexibility::Actor::Tick do
  it 'dispatches the scheduled tick on the module discovered by the host' do
    actor = described_class.allocate
    expect(actor.remote_invocable?).to be(false)
    expect(actor.use_runner?).to be(false)
    expect(actor.runner_class).to eq(Legion::Extensions::Agentic::Executive::Flexibility::Runners::CognitiveFlexibility)
    expect(actor.time).to eq(10)
    expect(actor.runner_class.public_send(actor.runner_function)).to include(success: true, switch_cost: a_kind_of(Numeric))
  end

  it 'reads only the Executive timer interval and rejects a disabled interval' do
    actor = described_class.allocate
    Legion::Settings.with_overlay(extensions: { agentic: { executive: { flexibility: { tick_seconds: 15 } } } }) do
      expect(actor.time).to eq(15)
    end
    Legion::Settings.with_overlay(extensions: { agentic: { executive: { flexibility: { tick_seconds: 0 } } } }) do
      expect { actor.time }.to raise_error(ArgumentError, /tick_seconds/)
    end
    expect(actor.time).to eq(10)
  end
end
