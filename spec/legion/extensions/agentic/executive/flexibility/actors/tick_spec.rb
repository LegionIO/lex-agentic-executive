# frozen_string_literal: true

require 'legion/extensions/agentic/executive/flexibility/actors/tick'

RSpec.describe Legion::Extensions::Agentic::Executive::Flexibility::Actor::Tick do
  it 'dispatches the scheduled tick on the module discovered by the host' do
    actor = described_class.allocate
    expect(actor.use_runner?).to be(false)
    expect(actor.runner_class).to eq(Legion::Extensions::Agentic::Executive::Flexibility::Runners::CognitiveFlexibility)
    host = Object.new.extend(actor.runner_class)
    expect(host.public_send(actor.runner_function)).to include(success: true, switch_cost: a_kind_of(Numeric))
  end
end
