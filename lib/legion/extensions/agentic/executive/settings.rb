# frozen_string_literal: true

require 'legion/settings'
require 'legion/extensions/agentic/executive/disengagement/helpers/constants'

module Legion
  module Extensions
    module Agentic
      # Registers native defaults for the Executive faculty bundle.
      module Executive
        extend Legion::Settings::Helper

        # Saved version 1 evidence must still satisfy the original admission
        # and grounding rules, even when new work has stricter requirements.
        EVIDENCE_FLOORS = { min_explicit_confidence: 0.8, min_inferred_confidence: 0.7, min_inferred_evidence: 2 }.freeze
        GROUNDING_WORDS = %w[
          the and are was for but let can its you with before after that this then each every your from into when what how their some they them should
          have need needs there make work prepare plan report check checks verify test guide example include includes
          una uno dos del los las con por que hay para como cuando cada esta este entre antes despues desde mismo misma tiene incluye hacer debe
          les des une pour chaque avec dans autre cette avant apres vous elles
          der die das und mit eine dieser diese einen wird sich oder
        ].freeze

        # Fixed v1 response format and complete-item delivery bounds. Stored
        # responses are decoded against these ceilings even after a policy change.
        PROMPT_CEILINGS = {
          max_preferences: 6, title_characters: 160, body_bytes: 3500, item_bytes: 4096,
          list_items: 4, detail_characters: 320, list_item_characters: 240
        }.freeze

        # The implemented MCP operations have fixed input and result contracts.
        # The operator selects the subset available to an admitted goal.
        KNOWLEDGE_RETRIEVE = 'legion-knowledge-query-retrieve'
        APOLLO_QUERY = 'legion-apollo-knowledge-query_knowledge'
        PLEXUS_REVIEW = 'legion-llm_plexus-deathmatch-request'
        SYNAPSE_REFLECTION = 'legion-synapse-gaia_report-gaia_reflection'
        RESEARCH_OPERATIONS = { knowledge: KNOWLEDGE_RETRIEVE, apollo: APOLLO_QUERY, plexus: PLEXUS_REVIEW, synapse: SYNAPSE_REFLECTION }.freeze

        def self.default_settings(**)
          {
            executive_function: { recovery_seconds: 30, max_update_history: 200 },
            disengagement:      { max_goals: Legion::Extensions::Agentic::Executive::Disengagement::Helpers::Constants::MAX_GOALS },
            inhibition:         { max_retained_impulses: 200 },
            flexibility:        {
              tick_seconds: 10, max_task_sets: 30, max_rules_per_set: 20, max_switch_history: 200,
              switch_cost_base: 0.15, switch_cost_decay: 0.02, adaptation_alpha: 0.1, flexibility_floor: 0.1, default_flexibility: 0.6,
              default_activation: 0.5, activation_step: 0.2, active_threshold: 0.5, perseveration_threshold: 0.7,
              thresholds: { fluid: 0.8, flexible: 0.6, moderate: 0.4, rigid: 0.2 }
            },
            working_memory:     {
              capacity: 4, chunk_bonus: 3, decay_rate: 0.15, rehearsal_boost: 0.3, max_age_ticks: 30,
              interference_threshold: 0.7, consolidation_threshold: 0.8,
              priority_levels: { critical: 1.0, high: 0.75, normal: 0.5, low: 0.25, background: 0.1 },
              load_levels: { overloaded: 1.0, high: 0.75, moderate: 0.5, low: 0.25, idle: 0.0 }
            },
            volition:           {
              max_intentions: 7, intention_decay: 0.05, intention_floor: 0.1, max_intention_age: 100, reinforcement: 0.1, history_limit: 20,
              drive_threshold: 0.15, drive_weights: { curiosity: 0.25, corrective: 0.20, urgency: 0.20, epistemic: 0.20, social: 0.15 },
              signal_weights: { intensity: 0.7, health_gap: 0.6, arousal: 0.5, confidence_gap: 0.6, peers: 0.4 },
              count_scales: { wonders: 5, adaptations: 3, predictions: 10, peers: 5 },
              gut_strength: { alarm: 1.0, heightened: 0.7, explore: 0.5, attend: 0.4, calm: 0.05 },
              absorption: { critical: 0.85, warning: 0.55, per_domain: 0.05 },
              insight_threshold: 50, priority_order: { critical: 0, urgent: 1, normal: 2, low: 3, ambient: 4 }
            },
            goal_cache_ttl:     86_400,
            goal_management:    {
              max_goals: 500, max_depth: 10, highest_priority_limit: 5, default_priority: 0.5, priority_boost: 0.1, priority_decay: 0.02,
              urgency_boost: { critical: 0.3, high: 0.2, moderate: 0.1, low: 0.05 },
              priority_thresholds: { critical: 0.8, high: 0.6, moderate: 0.4, low: 0.2 },
              progress_thresholds: { complete: 0.9, nearly_done: 0.7, in_progress: 0.4, started: 0.1 },
              conflict_thresholds: { severe: 0.8, significant: 0.6, moderate: 0.4, minor: 0.2 },
              base_priority:           { prevention: 0.65, skill_gap: 0.60, inquiry: 0.55, preparation: 0.50 },
              explicit_priority: 0.95, support_boost: 0.04, min_support: 2,
              max_open: 16, max_closed: 16, max_prior_grades: 16, max_evidence: 8,
              **EVIDENCE_FLOORS,
              max_waiting:             4,
              candidate_limit:         32,
              attempt_limit:           12,
              retry_seconds:           60,
              research:                {
                enabled: true, stages: { plan: true, work: true, verify: true },
                tools: { knowledge: true, apollo: true, plexus: true, synapse: true },
                max_rounds: 3, max_turns_per_goal: 36, max_items: 4,
                question_characters: 512, max_output_tokens: 4_096, max_elapsed_seconds: 45, evidence_bytes: 65_536, plexus_turns: 2
              },
              prompt:                  PROMPT_CEILINGS.dup,
              stop_words:              GROUNDING_WORDS.dup
            }
          }
        end
      end
    end
  end
end

# GAIA and standalone clients can load goal management before extension discovery.
Legion::Settings.get.load_module_settings(extensions: { agentic: { executive: Legion::Extensions::Agentic::Executive.default_settings } })
