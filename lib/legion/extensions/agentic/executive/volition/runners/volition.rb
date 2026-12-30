# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Volition
          module Runners
            module Volition
              include Legion::Logging::Helper
              extend self

              def form_intentions(tick_results: {}, cognitive_state: {}, bond_state: {}, include_sources: false, **)
                drives = Legion::Extensions::Agentic::Executive::Volition::Helpers::DriveSynthesizer.synthesize(
                  tick_results:    tick_results,
                  cognitive_state: cognitive_state
                )

                new_intentions = Legion::Extensions::Agentic::Executive::Volition::Helpers::DriveSynthesizer.generate_intentions(
                  drives, cognitive_state: cognitive_state
                )
                pushed_intentions = []
                new_intentions.each do |intention|
                  outcome = intention_stack.push!(intention: intention)
                  pushed_intentions << intention if outcome == :pushed
                end

                expired = intention_stack.decay_all
                dominant = Legion::Extensions::Agentic::Executive::Volition::Helpers::DriveSynthesizer.dominant_drive(drives)
                current = intention_stack.top
                proactive = evaluate_proactive_outreach(tick_results, bond_state)

                if tick_results.any? || cognitive_state.any? || new_intentions.any? || expired.positive? || proactive
                  log.debug do
                    "[volition] action=form_intentions candidates=#{new_intentions.size} pushed=#{pushed_intentions.size} " \
                      "expired=#{expired} active=#{intention_stack.active_count} has_current=#{!current.nil?}"
                  end
                end

                result = {
                  drives:             drives,
                  dominant_drive:     dominant,
                  new_intentions:     pushed_intentions.map { |i| format_intention(i) },
                  expired:            expired,
                  active_intentions:  intention_stack.active_count,
                  current_intention:  format_intention(current),
                  proactive_outreach: proactive
                }

                result[:intention_sources] = accepted_sources(pushed_intentions, current) if include_sources == true

                if @goal_bridge
                  bridge_result = @goal_bridge.bridge_intentions(pushed_intentions)
                  result[:bridge_result] = bridge_result
                end

                result
              end

              def current_intention(**)
                intention = intention_stack.top
                log.debug { "[volition] action=current_intention found=#{!intention.nil?}" }
                return { intention: nil, has_will: false } unless intention

                {
                  intention: format_intention(intention),
                  has_will:  true,
                  drive:     intention[:drive],
                  goal:      intention[:goal],
                  salience:  intention[:salience]
                }
              end

              def complete_intention(intention_id:, **)
                result = intention_stack.complete!(intention_id: intention_id)
                log.info "[volition] complete result=#{result}"
                { status: result, intention_id: intention_id }
              end

              def suspend_intention(intention_id:, **)
                result = intention_stack.suspend!(intention_id: intention_id)
                log.info "[volition] suspend result=#{result}"
                { status: result, intention_id: intention_id }
              end

              def resume_intention(intention_id:, **)
                result = intention_stack.resume!(intention_id: intention_id)
                log.info "[volition] resume result=#{result}"
                { status: result, intention_id: intention_id }
              end

              def reinforce_intention(intention_id:, amount: Legion::Extensions::Agentic::Executive.settings[:volition][:reinforcement], **)
                result = intention_stack.reinforce(intention_id, amount: amount)
                log.debug { "[volition] action=reinforce_intention status=#{result}" }
                { status: result, intention_id: intention_id }
              end

              def form_absorption_intention(domains_at_risk:, neighboring_agents: [], severity: :warning, **)
                domains = Array(domains_at_risk)
                neighbors = Array(neighboring_agents)

                return { success: false, reason: :no_domains } if domains.empty?

                values = Legion::Extensions::Agentic::Executive.settings[:volition][:absorption]
                base_salience = severity.to_sym == :critical ? values[:critical] : values[:warning]
                salience = [base_salience + (domains.size * values[:per_domain]), 1.0].min

                intention = Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
                  drive:    :epistemic,
                  domain:   :knowledge,
                  goal:     "absorb knowledge for domains: #{domains.join(', ')}",
                  salience: salience,
                  context:  { domains_at_risk: domains, target_agents: neighbors, severity: severity,
                             triggered_by: :knowledge_vulnerability }
                )

                result = intention_stack.push!(intention: intention)
                log.info "[volition] absorption intention formed domain_count=#{domains.size} " \
                         "neighbors=#{neighbors.size} salience=#{salience.round(2)} result=#{result}"

                {
                  success:      %i[pushed duplicate].include?(result),
                  result:       result,
                  intention_id: intention[:intention_id],
                  salience:     salience,
                  domains:      domains,
                  targets:      neighbors
                }
              end

              def volition_status(**)
                stats = intention_stack.stats
                drives = Legion::Extensions::Agentic::Executive::Volition::Helpers::DriveSynthesizer.synthesize(tick_results: {}, cognitive_state: {})

                log.debug { "[volition] action=volition_status active=#{stats[:active]} total=#{stats[:total]}" }
                {
                  success:         true,
                  intention_stats: stats,
                  current_drives:  drives,
                  has_will:        stats[:active].positive?,
                  dominant_drive:  Legion::Extensions::Agentic::Executive::Volition::Helpers::DriveSynthesizer.dominant_drive(drives)
                }
              end

              def intention_history(limit: Legion::Extensions::Agentic::Executive.settings[:volition][:history_limit], **)
                all = intention_stack.intentions.last(limit)
                log.debug { "[volition] action=intention_history count=#{all.size}" }
                {
                  intentions: all.map { |i| format_intention(i) },
                  count:      all.size
                }
              end

              private

              def accepted_sources(pushed, current)
                (pushed + [current]).compact.uniq { |entry| entry[:intention_id] }.each_with_object({}) do |entry, sources|
                  next unless Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.active?(entry)

                  source = Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.copy_source(source: entry.dig(:context, :source))
                  sources[entry[:intention_id].dup.freeze] = source if source
                end.freeze
              end

              def intention_stack
                @intention_stack ||= Legion::Extensions::Agentic::Executive::Volition::Helpers::IntentionStack.new
              end

              def format_intention(intention)
                return nil unless intention

                {
                  intention_id: intention[:intention_id],
                  drive:        intention[:drive],
                  drive_label:  Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.drive_label(intention[:drive]),
                  domain:       intention[:domain],
                  goal:         intention[:goal],
                  salience:     intention[:salience].round(3),
                  state:        intention[:state],
                  age_ticks:    intention[:age_ticks]
                }
              end

              def evaluate_proactive_outreach(tick_results, bond_state)
                return nil unless bond_state.is_a?(Hash) && bond_state[:partner_bond]

                partner = bond_state[:partner_bond]
                return nil if partner[:style] == :avoidant

                triggers = collect_proactive_triggers(tick_results, partner)
                return nil if triggers.empty?

                order = Legion::Extensions::Agentic::Executive.settings[:volition][:priority_order]
                best = triggers.min_by { |trigger| order[trigger[:priority]] }
                { type: Legion::Extensions::Agentic::Executive::Volition::Helpers::Constants::PROACTIVE_INTENT_TYPE, trigger: best, all_triggers: triggers }
              end

              def collect_proactive_triggers(tick_results, partner)
                triggers = []

                threshold = Legion::Extensions::Agentic::Executive.settings[:volition][:insight_threshold]
                insight = tick_results.dig(:dream_reflection, :insight)
                triggers << { reason: :insight, content: insight, priority: :low } if insight.is_a?(String) && insight.length > threshold

                triggers << { reason: :check_in, content: nil, priority: :normal } if partner[:absence_exceeds_pattern]

                (partner[:milestones_today] || []).each do |ms|
                  desc = ms.is_a?(Hash) ? (ms[:description] || ms['description']) : ms.to_s
                  triggers << { reason: :milestone, content: desc, priority: :low }
                end

                agenda = tick_results.dig(:agenda_formation, :agenda) || []
                agenda.select { |a| a[:domain] == :partner }.each do |item|
                  triggers << { reason: :curiosity, content: item[:question], priority: :low }
                end

                triggers
              end
            end
          end
        end
      end
    end
  end
end
