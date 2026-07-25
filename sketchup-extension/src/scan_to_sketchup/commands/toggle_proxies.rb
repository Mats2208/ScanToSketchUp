# frozen_string_literal: true

require_relative "import_scan"
require_relative "../logging/logger"

module ScanToSketchUp
  module Commands
    # Shows / hides every "04 Proxy Objects" category group in the model. Proxies
    # are a visual aid, so the designer can toggle them off while working on the
    # real components. Visibility is a single undoable operation.
    module ToggleProxies
      module_function

      def run
        model = Sketchup.active_model
        groups = proxy_categories(model)
        if groups.empty?
          ::UI.messagebox("No hay objetos proxy importados.") if defined?(::UI)
          return
        end

        # If any is currently visible, hide all; otherwise show all.
        make_hidden = groups.any? { |g| !g.hidden? }
        model.start_operation("Toggle Proxies", true)
        groups.each { |g| g.hidden = make_hidden }
        model.commit_operation
        Logging::Logger.info("toggle proxies hidden=#{make_hidden} count=#{groups.length}")
      end

      # The "04 Proxy Objects" groups live nested inside each project root group,
      # so search the whole group tree.
      def proxy_categories(model)
        all_groups(model.entities).select { |g| g.name == ImportScan::CATEGORY_PROXIES }
      end
      private_class_method :proxy_categories

      def all_groups(entities)
        groups = []
        entities.grep(Sketchup::Group).each do |g|
          groups << g
          groups.concat(all_groups(g.entities))
        end
        groups
      end
      private_class_method :all_groups
    end
  end
end
