# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module WorkingMemory
          module Runners
            # Local callable operations for working memory items, rehearsal and retrieval.
            module WorkingMemory
              include Legion::Logging::Helper

              def buffer(**)
                @buffer ||= Legion::Extensions::Agentic::Executive::WorkingMemory::Helpers::Buffer.new
              end

              def update_working_memory(**)
                buffer.tick_decay
                candidates = buffer.consolidation_candidates
                log.debug { "[working_memory] action=tick size=#{buffer.size} candidates=#{candidates.size}" } if buffer.size.positive?
                { success: true, status: buffer.to_h, consolidation_candidates: candidates.map(&:to_h) }
              end

              def store_item(content:, buffer_type: :episodic, priority: :normal, tags: [], **)
                item = buffer.store(content: content, buffer_type: buffer_type, priority: priority, tags: tags)
                unless item
                  log.debug { '[working_memory] action=store_item status=refused reason=limit_reached' }
                  return { success: false, reason: :limit_reached }
                end

                log.debug { "[working_memory] action=store_item status=stored size=#{buffer.size}" }
                { success: true, item: item.to_h }
              end

              def retrieve_item(id:, **)
                item = buffer.retrieve(id)
                log.debug { "[working_memory] action=retrieve_item found=#{!item.nil?}" }
                return { success: false, reason: :not_found } unless item

                { success: true, item: item.to_h }
              end

              def rehearse_item(id:, **)
                item = buffer.rehearse(id)
                return { success: false, reason: :not_found } unless item

                log.debug { "[working_memory] action=rehearse_item activation=#{item.activation.round(4)}" }
                { success: true, item: item.to_h }
              end

              def retrieve_by_tag(tag:, **)
                items = buffer.retrieve_by_tag(tag)
                log.debug { "[working_memory] action=retrieve_by_tag count=#{items.size}" }
                { success: true, items: items.map(&:to_h), count: items.size }
              end

              def retrieve_by_type(buffer_type:, **)
                items = buffer.retrieve_by_type(buffer_type)
                log.debug { "[working_memory] action=retrieve_by_type count=#{items.size}" }
                { success: true, items: items.map(&:to_h), count: items.size }
              end

              def remove_item(id:, **)
                buffer.remove(id)
                log.debug { "[working_memory] action=remove_item size=#{buffer.size}" }
                { success: true }
              end

              def buffer_status(**)
                status = buffer.to_h
                log.debug { "[working_memory] action=buffer_status size=#{status[:size]} capacity=#{status[:capacity]}" }
                { success: true, status: status }
              end

              def consolidation_candidates(**)
                candidates = buffer.consolidation_candidates
                log.debug { "[working_memory] action=consolidation_candidates count=#{candidates.size}" } if candidates.any?
                { success: true, candidates: candidates.map(&:to_h), count: candidates.size }
              end

              def working_memory_stats(**)
                stats = {
                  success:    true,
                  size:       buffer.size,
                  capacity:   buffer.capacity,
                  load:       buffer.current_load.round(4),
                  load_level: buffer.load_level,
                  full:       buffer.full?,
                  available:  buffer.available_slots
                }
                log.debug { "[working_memory] action=working_memory_stats size=#{stats[:size]} available=#{stats[:available]}" }
                stats
              end

              def clear_buffer(**)
                buffer.clear
                log.debug { '[working_memory] action=clear_buffer status=cleared' }
                { success: true }
              end

              def find_interference(id:, **)
                item = buffer.retrieve(id)
                unless item
                  log.debug { '[working_memory] action=find_interference status=unavailable reason=not_found' }
                  return { success: false, reason: :not_found }
                end

                interfering = buffer.items.select { |other| other.id != id && item.interferes_with?(other) }
                log.debug { "[working_memory] action=find_interference count=#{interfering.size}" }
                { success: true, item_id: id, interfering: interfering.map(&:to_h), count: interfering.size }
              end
            end
          end
        end
      end
    end
  end
end
