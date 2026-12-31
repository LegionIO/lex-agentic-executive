# frozen_string_literal: true

require 'securerandom'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module WorkingMemory
          module Helpers
            # Represents one working memory item and its activation state.
            class BufferItem
              attr_reader :id, :content, :buffer_type, :priority, :tags, :created_at
              attr_accessor :activation, :rehearsal_count, :age_ticks

              def initialize(content:, buffer_type: :episodic, priority: :normal, tags: [], **)
                @id              = SecureRandom.uuid
                @content         = content
                @buffer_type     = buffer_type
                @priority        = priority
                @tags            = tags
                levels = Legion::Extensions::Agentic::Executive.settings[:working_memory][:priority_levels]
                @activation = levels.fetch(priority, levels[:normal])
                @rehearsal_count = 0
                @age_ticks       = 0
                @created_at      = Time.now.utc
              end

              def rehearse
                @rehearsal_count += 1
                @activation = [@activation + Legion::Extensions::Agentic::Executive.settings[:working_memory][:rehearsal_boost], 1.0].min
                @age_ticks = 0
              end

              def decay
                @age_ticks += 1
                @activation = [@activation - Legion::Extensions::Agentic::Executive.settings[:working_memory][:decay_rate], 0.0].max
              end

              def expired?
                @age_ticks >= Legion::Extensions::Agentic::Executive.settings[:working_memory][:max_age_ticks] || @activation <= 0.0
              end

              def consolidation_ready?
                @activation >= Legion::Extensions::Agentic::Executive.settings[:working_memory][:consolidation_threshold]
              end

              def interferes_with?(other)
                return false unless other.is_a?(Legion::Extensions::Agentic::Executive::WorkingMemory::Helpers::BufferItem)
                return false if @buffer_type != other.buffer_type

                threshold = Legion::Extensions::Agentic::Executive.settings[:working_memory][:interference_threshold]
                @tags.any? { |t| other.tags.include?(t) } && (@activation - other.activation).abs < threshold
              end

              def to_h
                {
                  id:                  @id,
                  content:             @content,
                  buffer_type:         @buffer_type,
                  priority:            @priority,
                  activation:          @activation.round(4),
                  rehearsal_count:     @rehearsal_count,
                  age_ticks:           @age_ticks,
                  expired:             expired?,
                  consolidation_ready: consolidation_ready?
                }
              end
            end
          end
        end
      end
    end
  end
end
