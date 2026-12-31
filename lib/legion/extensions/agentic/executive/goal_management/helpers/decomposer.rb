# frozen_string_literal: true

require 'legion/json'
require 'legion/logging'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Packages the local APIs for goal hierarchies and scoped work.
            module Decomposer
              extend Legion::JSON::Helper
              extend Legion::Logging::Helper

              extend self

              DOMAIN_TEMPLATES = {
                safety:     ->(c) { ["diagnose: #{c}", "implement fix for: #{c}", "verify health after: #{c}"] },
                cognition:  ->(c) { ["analyze gaps in: #{c}", "design approach for: #{c}", "validate: #{c}"] },
                perception: ->(c) { ["observe current state of: #{c}", "identify patterns in: #{c}", "calibrate: #{c}"] }
              }.freeze

              def decompose(goal:, strategy: :heuristic, **)
                sub_goals, strategy_used = case strategy
                                           when :llm
                                             result = decompose_with_llm(goal)
                                             result ? [result, :llm] : [decompose_heuristic(goal), :heuristic]
                                           else
                                             [decompose_heuristic(goal), :heuristic]
                                           end
                log.info "[decomposer] action=decompose strategy=#{strategy_used} sub_goals=#{sub_goals.size}"
                { success: true, sub_goals: sub_goals, strategy_used: strategy_used }
              end

              def decompose_heuristic(goal)
                content = goal[:content].to_s.downcase
                domain  = (goal[:domain] || :general).to_sym
                steps   = decompose_by_domain(content, domain) || default_steps(content)
                priority = goal[:priority]
                priority = Legion::Extensions::Agentic::Executive.settings[:goal_management][:default_priority] if priority.nil?
                steps.map { |step| { content: step, domain: domain, priority: priority } }
              end

              def decompose_with_llm(goal)
                # Bundler can load only the optional LLM version when the host
                # skips the service. The namespace alone cannot accept a chat.
                return nil unless defined?(Legion::LLM.chat)

                prompt = build_decomposition_prompt(goal)
                context = +''
                context << " goal_id=#{goal[:id]}" if goal[:id]
                context << " task_id=#{goal[:task_id]}" if goal[:task_id]
                log.unknown("action=gaia_llm_call source=lex-agentic-executive operation=decompose api=chat input_bytes=#{prompt.bytesize}#{context}")
                response = Legion::LLM.chat(
                  message: prompt,
                  tools: [], tool_choice: { mode: :none }, debate: false,
                  caller: { extension: 'lex-agentic-executive', operation: 'decompose',
                            requested_by: { identity: 'gaia:executive', type: :service, credential: :internal } }
                )
                parse_sub_goals(extract_response_content(response, prompt, context: context), goal[:domain])
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :decompose_with_llm)
                nil
              end

              def decompose_by_domain(content, domain)
                template = DOMAIN_TEMPLATES[domain]
                return nil unless template

                template.call(content)
              end

              def default_steps(content)
                [
                  "analyze current state of: #{content}",
                  "plan approach for: #{content}",
                  "execute: #{content}",
                  "verify result of: #{content}"
                ]
              end

              def build_decomposition_prompt(goal)
                <<~PROMPT
                  Decompose this goal into 2-5 concrete sub-goals. Return JSON array.
                  Goal: #{goal[:content]}
                  Domain: #{goal[:domain]}
                  Each sub-goal: {"content": "action description", "domain": "#{goal[:domain]}", "priority": 0.0-1.0}
                  Return ONLY the JSON array, no other text.
                PROMPT
              end

              def parse_sub_goals(content, domain)
                return nil unless content

                cleaned = content.gsub(/```(?:json)?\s*\n?/, '').strip
                data = json_load(cleaned)
                return nil unless data.is_a?(Array) && !data.empty? && data.all?(Hash)

                data.map do |sg|
                  kind = sg.fetch(:domain, domain)
                  break unless kind.is_a?(String) || kind.is_a?(Symbol)

                  priority = sg.fetch(:priority) { Legion::Extensions::Agentic::Executive.settings[:goal_management][:default_priority] }
                  break unless priority.is_a?(Numeric) || priority.is_a?(String)

                  {
                    content:  sg.fetch(:content, '').to_s,
                    domain:   kind.to_sym,
                    priority: priority.to_f.clamp(0.0, 1.0)
                  }
                end
              rescue Legion::JSON::ParseError => e
                handle_exception(e, level: :warn, operation: :parse_sub_goals)
                nil
              end

              def extract_response_content(response, prompt, context: '', session: true, **)
                # The optional LLM plugin returns a completed response on current
                # hosts. Older clients also support text, hashes and a single ask.
                return completed_text(response: response) if defined?(Legion::LLM::Inference::Response) && response.is_a?(Legion::LLM::Inference::Response)
                return response.strip if response.is_a?(String)
                return response.content if response.respond_to?(:content)

                if session && response.respond_to?(:ask)
                  log.unknown("action=gaia_llm_call source=lex-agentic-executive operation=decompose api=ask input_bytes=#{prompt.bytesize}#{context}")
                  asked = response.ask(prompt)
                  return extract_response_content(asked, prompt, context: context, session: false)
                end

                return nil unless response.is_a?(Hash)

                response[:content] || response['content'] ||
                  response.dig(:message, :content) || response.dig('message', 'content') ||
                  response[:response] || response['response']
              end

              def completed_text(response:, **)
                return unless response.tools == [] && response.stop.is_a?(Hash) && %i[end_turn stop_sequence].include?(response.stop[:reason])
                return unless response.message.is_a?(Hash) && response.message[:role] == :assistant

                content = response.message[:content]
                content if content.is_a?(String) && content.valid_encoding?
              end
            end
          end
        end
      end
    end
  end
end
