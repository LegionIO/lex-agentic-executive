# frozen_string_literal: true

require 'legion/settings'

module Legion
  module Extensions
    module Agentic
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

        def self.default_settings(**)
          {
            flexibility:     { tick_seconds: 10 },
            goal_cache_ttl:  86_400,
            goal_management: {
              base_priority:           { prevention: 0.65, skill_gap: 0.60, inquiry: 0.55, preparation: 0.50 },
              explicit_priority:       0.95,
              support_boost:           0.04,
              min_support:             2,
              max_open:                16,
              max_closed:              16,
              max_evidence:            8,
              min_explicit_confidence: EVIDENCE_FLOORS[:min_explicit_confidence],
              min_inferred_confidence: EVIDENCE_FLOORS[:min_inferred_confidence],
              min_inferred_evidence:   EVIDENCE_FLOORS[:min_inferred_evidence],
              max_waiting:             4,
              candidate_limit:         32,
              attempt_limit:           12,
              retry_seconds:           60,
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
