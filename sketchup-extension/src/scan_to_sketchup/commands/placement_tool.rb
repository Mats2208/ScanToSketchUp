# frozen_string_literal: true

module ScanToSketchUp
  module Commands
    # Interactive placement tool: moves an already-built GROUP (an imported scan or
    # reference mesh, initially at the model origin) to the point the user clicks.
    #
    # Keeping it a Group — rather than converting to a ComponentDefinition and
    # using model.place_component — means the scan's proxies, attributes and the
    # whole downstream pipeline (proxy replacement in ComponentOps) stay exactly
    # as they are. This class only touches the SketchUp API inside its methods, so
    # it loads fine outside SketchUp (tests never instantiate it).
    class PlacementTool
      def initialize(group, label = "Colocar")
        @group = group
        @label = label
        @ip = Sketchup::InputPoint.new
      end

      def activate
        Sketchup.status_text = "Hacé click para colocar el escaneo. Esc para dejarlo en el origen."
      end

      def deactivate(view)
        view.invalidate
      end

      def onMouseMove(_flags, x, y, view)
        @ip.pick(view, x, y)
        view.tooltip = @ip.tooltip.to_s
        view.invalidate
      end

      def onLButtonDown(_flags, x, y, view)
        @ip.pick(view, x, y)
        point = @ip.position
        model = view.model
        return finish(model) unless @group && @group.valid? && point

        model.start_operation(@label, true)
        # The group was built at the model origin, so translating by +point+ moves
        # its origin (the scan corner) to the clicked point.
        @group.transform!(Geom::Transformation.translation(point))
        model.commit_operation
        finish(model)
      end

      def onCancel(_reason, view)
        finish(view.model)
      end

      def draw(view)
        @ip.draw(view) if @ip.valid?
      end

      private

      def finish(model)
        Sketchup.status_text = ""
        model.select_tool(nil)
      end
    end
  end
end
