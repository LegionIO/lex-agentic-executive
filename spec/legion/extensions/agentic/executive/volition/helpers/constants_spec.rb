# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Agentic::Executive::Volition::Helpers::Constants do
  describe 'proactive constants' do
    it 'defines PROACTIVE_TRIGGERS' do
      expect(described_class::PROACTIVE_TRIGGERS).to include(:insight, :check_in, :milestone, :curiosity)
    end

    it 'orders normal before low priority by default' do
      order = Legion::Extensions::Agentic::Executive.settings[:volition][:priority_order]
      expect(order).to be_a(Hash)
      expect(order[:normal]).to be < order[:low]
    end

    it 'defines PROACTIVE_INTENT_TYPE' do
      expect(described_class::PROACTIVE_INTENT_TYPE).to eq(:proactive_outreach)
    end
  end
end
