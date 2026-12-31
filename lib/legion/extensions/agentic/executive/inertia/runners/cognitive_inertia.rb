# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Inertia
          module Runners
            module CognitiveInertia
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::Inertia::Helpers::Constants

              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def form_belief(content:, engine: nil, domain: :factual, conviction: 0.5, **)
                eng = engine || default_engine
                belief = eng.form_belief(content: content, domain: domain, conviction: conviction)
                log.debug { '[inertia] action=form_belief status=created' }
                { success: true, belief: belief.to_h }
              end

              def challenge_belief(belief_id:, engine: nil, strength: 0.5, **)
                eng = engine || default_engine
                result = eng.challenge_belief(belief_id: belief_id, strength: strength)
                log.debug { "[inertia] action=challenge_belief found=#{!result.nil?}" }
                return { success: false, error: 'belief not found' } unless result

                { success: true, outcome: result[:outcome], belief: result[:belief].to_h }
              end

              def reinforce_belief(belief_id:, engine: nil, amount: 0.1, **)
                eng = engine || default_engine
                result = eng.reinforce_belief(belief_id: belief_id, amount: amount)
                log.debug { "[inertia] action=reinforce_belief found=#{!result.nil?}" }
                return { success: false, error: 'belief not found' } unless result

                { success: true, belief: result.to_h }
              end

              def entrenched_beliefs(engine: nil, **)
                eng = engine || default_engine
                beliefs = eng.entrenched_beliefs.map(&:to_h)
                log.debug { "[inertia] action=entrenched_beliefs count=#{beliefs.size}" }
                { success: true, beliefs: beliefs, count: beliefs.size }
              end

              def flexible_beliefs(engine: nil, **)
                eng = engine || default_engine
                beliefs = eng.flexible_beliefs.map(&:to_h)
                log.debug { "[inertia] action=flexible_beliefs count=#{beliefs.size}" }
                { success: true, beliefs: beliefs, count: beliefs.size }
              end

              def average_inertia(engine: nil, **)
                eng = engine || default_engine
                inertia = eng.average_inertia
                log.debug { "[inertia] action=average_inertia value=#{inertia.round(4)}" }
                { success: true, inertia: inertia }
              end

              def overall_flexibility(engine: nil, **)
                eng = engine || default_engine
                flexibility = eng.overall_flexibility
                log.debug { "[inertia] action=overall_flexibility value=#{flexibility.round(4)}" }
                { success: true, flexibility: flexibility }
              end

              def inertia_report(engine: nil, **)
                eng = engine || default_engine
                report = eng.inertia_report
                log.debug { "[inertia] action=inertia_report beliefs=#{report[:total_beliefs]} entrenched=#{report[:entrenched_count]}" }
                { success: true, report: report }
              end

              private

              def default_engine
                @default_engine ||= Legion::Extensions::Agentic::Executive::Inertia::Helpers::InertiaEngine.new
              end
            end
          end
        end
      end
    end
  end
end
