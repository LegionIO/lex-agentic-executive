# frozen_string_literal: true

require 'legion/extensions/agentic/executive/cognitive_debt/helpers/constants'
require 'legion/extensions/agentic/executive/cognitive_debt/helpers/debt_item'
require 'legion/extensions/agentic/executive/cognitive_debt/helpers/debt_engine'
require 'legion/extensions/agentic/executive/cognitive_debt/runners/cognitive_debt'

module Legion
  module Extensions
    module Agentic
      module Executive
        module CognitiveDebt
          # Local receiver for deferred cognitive work and repayment.
          class Client
            include Legion::Extensions::Agentic::Executive::CognitiveDebt::Runners::CognitiveDebt

            def initialize(engine: nil, **)
              @default_engine = engine || Legion::Extensions::Agentic::Executive::CognitiveDebt::Helpers::DebtEngine.new
            end

            attr_reader :default_engine
          end
        end
      end
    end
  end
end
