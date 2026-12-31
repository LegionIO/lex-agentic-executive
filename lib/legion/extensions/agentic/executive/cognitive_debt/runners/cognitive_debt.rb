# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/cognitive_debt/helpers/constants'
require 'legion/extensions/agentic/executive/cognitive_debt/helpers/debt_item'
require 'legion/extensions/agentic/executive/cognitive_debt/helpers/debt_engine'

module Legion
  module Extensions
    module Agentic
      module Executive
        module CognitiveDebt
          module Runners
            # Local callable operations for deferred cognitive work and repayment.
            module CognitiveDebt
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::CognitiveDebt::Helpers

              def create_debt(label:, debt_type:, principal: Legion::Extensions::Agentic::Executive::CognitiveDebt::Helpers::Constants::DEFAULT_PRINCIPAL,
                              domain: 'general', engine: nil, **)
                eng = engine || default_engine
                result = eng.create_debt(label: label, debt_type: debt_type, principal: principal, domain: domain)
                log.debug { "[cognitive_debt] action=create_debt created=#{result[:created] == true}" }
                result
              end

              def repay_debt(debt_id:, amount: Legion::Extensions::Agentic::Executive::CognitiveDebt::Helpers::Constants::REPAYMENT_RATE, engine: nil, **)
                eng = engine || default_engine
                result = eng.repay_debt(debt_id: debt_id, amount: amount)
                log.debug { "[cognitive_debt] action=repay_debt found=#{result[:found] == true} repaid=#{result[:repaid] == true}" }
                result
              end

              def accrue_interest(engine: nil, **)
                eng = engine || default_engine
                result = eng.accrue_all_interest
                log.debug { "[cognitive_debt] action=accrue_interest accrued=#{result[:accrued]}" } if result[:accrued].positive?
                result
              end

              def total_debt(engine: nil, **)
                eng = engine || default_engine
                cost = eng.total_debt
                log.debug { "[cognitive_debt] action=total_debt total=#{cost}" }
                { total_debt: cost }
              end

              def debt_by_type(debt_type:, engine: nil, **)
                eng = engine || default_engine
                result = eng.debt_by_type(debt_type: debt_type)
                log.debug { "[cognitive_debt] action=debt_by_type count=#{result[:count]}" }
                result
              end

              def debt_by_domain(domain:, engine: nil, **)
                eng = engine || default_engine
                result = eng.debt_by_domain(domain: domain)
                log.debug { "[cognitive_debt] action=debt_by_domain count=#{result[:count]}" }
                result
              end

              def most_costly(limit: 10, engine: nil, **)
                eng = engine || default_engine
                result = eng.most_costly(limit: limit)
                log.debug { "[cognitive_debt] action=most_costly count=#{result[:count]}" }
                result
              end

              def oldest_debts(limit: 10, engine: nil, **)
                eng = engine || default_engine
                result = eng.oldest_debts(limit: limit)
                log.debug { "[cognitive_debt] action=oldest_debts count=#{result[:count]}" }
                result
              end

              def debt_report(engine: nil, **)
                eng = engine || default_engine
                report = eng.debt_report
                log.debug { "[cognitive_debt] action=debt_report active=#{report[:active_count]} total=#{report[:total_debt]}" }
                report
              end

              def prune_repaid(engine: nil, **)
                eng = engine || default_engine
                result = eng.prune_repaid
                log.debug { "[cognitive_debt] action=prune_repaid pruned=#{result[:pruned]} remaining=#{result[:remaining]}" } if result[:pruned].positive?
                result
              end

              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)
            end
          end
        end
      end
    end
  end
end
