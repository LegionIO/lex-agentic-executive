# frozen_string_literal: true

require 'legion/extensions/agentic/executive/settings'
require 'legion/extensions/agentic/executive/working_memory/helpers/constants'
require 'legion/extensions/agentic/executive/working_memory/helpers/buffer_item'

module Legion
  module Extensions
    module Agentic
      module Executive
        module WorkingMemory
          module Helpers
            # Retains working memory items and applies rehearsal, decay and interference.
            class Buffer
              attr_reader :items

              def initialize
                @items = []
              end

              def store(content:, buffer_type: :episodic, priority: :normal, tags: [], **)
                return if capacity.zero?

                item = Legion::Extensions::Agentic::Executive::WorkingMemory::Helpers::BufferItem.new(
                  content: content, buffer_type: buffer_type, priority: priority, tags: tags
                )
                @items << item
                evict_if_over_capacity
                item
              end

              def retrieve(id)
                @items.find { |i| i.id == id }
              end

              def retrieve_by_tag(tag)
                @items.select { |i| i.tags.include?(tag) }
              end

              def retrieve_by_type(buffer_type)
                @items.select { |i| i.buffer_type == buffer_type }
              end

              def rehearse(id)
                item = retrieve(id)
                return nil unless item

                item.rehearse
                item
              end

              def remove(id)
                @items.reject! { |i| i.id == id }
              end

              def tick_decay
                @items.each(&:decay)
                @items.reject!(&:expired?)
              end

              def consolidation_candidates
                @items.select(&:consolidation_ready?)
              end

              def current_load
                slots = capacity
                return 0.0 if slots.zero?

                (@items.size.to_f / slots).clamp(0.0, 1.0)
              end

              def load_level
                load = current_load
                levels = Legion::Extensions::Agentic::Executive.settings[:working_memory][:load_levels]
                Legion::Extensions::Agentic::Executive::WorkingMemory::Helpers::Constants::LOAD_LABELS.find { |label| load >= levels[label] } || :idle
              end

              def capacity
                values = Legion::Extensions::Agentic::Executive.settings[:working_memory]
                base = values[:capacity]
                bonus = values[:chunk_bonus]
                unless [base, bonus].all? { |value| value.is_a?(Integer) && !value.negative? }
                  raise ArgumentError, 'working_memory.capacity and chunk_bonus must be nonnegative integers'
                end
                return 0 if base.zero?

                chunked = @items.group_by { |item| item.tags.first }.count { |_, group| group.size > 1 }
                base + [chunked, bonus].min
              end

              def available_slots
                [capacity - @items.size, 0].max
              end

              def full?
                @items.size >= capacity
              end

              def clear
                @items.clear
              end

              def size
                @items.size
              end

              def to_h
                {
                  size:       @items.size,
                  capacity:   capacity,
                  load:       current_load.round(4),
                  load_level: load_level,
                  by_type:    items_by_type,
                  available:  available_slots
                }
              end

              def evict_if_over_capacity
                return unless @items.size > capacity

                @items.sort_by!(&:activation)
                # Removing items can also remove a chunk and reduce available capacity.
                @items.size.times do
                  excess = @items.size - capacity
                  break unless excess.positive?

                  @items.shift(excess)
                end
              end

              def items_by_type
                Legion::Extensions::Agentic::Executive::WorkingMemory::Helpers::Constants::BUFFER_TYPES.to_h do |type|
                  [type, @items.count { |item| item.buffer_type == type }]
                end
              end
            end
          end
        end
      end
    end
  end
end
