# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module Volition
          module Helpers
            module Constants
              # Drive labels for narrative output
              DRIVE_LABELS = {
                curiosity:  'knowledge seeking',
                corrective: 'self-improvement',
                urgency:    'urgent response',
                epistemic:  'uncertainty reduction',
                social:     'collaborative engagement'
              }.freeze

              # Intention states
              STATES = %i[active suspended completed expired].freeze

              # Proactive outreach triggers
              PROACTIVE_TRIGGERS = %i[insight check_in milestone curiosity].freeze

              # Intent type for proactive outreach
              PROACTIVE_INTENT_TYPE = :proactive_outreach
            end
          end
        end
      end
    end
  end
end
