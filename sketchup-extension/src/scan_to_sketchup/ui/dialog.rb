# frozen_string_literal: true

require "json"
require_relative "callbacks"
require_relative "../logging/logger"

module ScanToSketchUp
  module UI
    # Owns the single UI::HtmlDialog and the JS <-> Ruby bridge. JavaScript calls
    # `sketchup.scan_action(json)` with { requestId, action, params }; we validate
    # and dispatch through Callbacks, then resolve the JS promise with the
    # response. Ruby never receives or runs JS-supplied code.
    module Dialog
      HTML_FILE = File.expand_path("web/index.html", __dir__)

      @dialog = nil

      module_function

      # Opens the dialog and switches to +view+
      # ("projects" | "scene" | "components" | "settings").
      def show(view = "projects")
        @pending_view = view
        dlg = instance
        if visible?(dlg)
          switch_view(dlg, view)
        else
          # The initial view is applied once the page signals it is ready
          # (see the "ready" action); @pending_view is stashed above.
          dlg.show
        end
        dlg
      end

      # Returns a live dialog. A closed HtmlDialog loses its action callbacks when
      # re-shown, which breaks the JS bridge ("scan_action is not a function"), so
      # we rebuild a fresh one (with callbacks re-registered) whenever the current
      # one is not visible. A visible dialog is reused.
      def instance
        return @dialog if @dialog && visible?(@dialog)

        @dialog = build_dialog
      end

      def visible?(dlg)
        dlg.respond_to?(:visible?) && dlg.visible?
      rescue StandardError
        false
      end
      private_class_method :visible?

      def build_dialog
        dlg = ::UI::HtmlDialog.new(
          dialog_title: "Scan To SketchUp",
          preferences_key: "com.scantosketchup.dialog",
          scrollable: true,
          resizable: true,
          width: 900,
          height: 640,
          min_width: 620,
          min_height: 420,
          style: ::UI::HtmlDialog::STYLE_DIALOG
        )
        # Register the callback BEFORE loading the HTML so window.sketchup.scan_action
        # is available as soon as the page's JS runs.
        register_callback(dlg)
        dlg.set_file(HTML_FILE)
        dlg
      end
      private_class_method :build_dialog

      def register_callback(dlg)
        dlg.add_action_callback("scan_action") do |_ctx, payload|
          handle_payload(dlg, payload)
        end
      end
      private_class_method :register_callback

      def handle_payload(dlg, payload)
        message = parse_payload(payload)
        request_id = message["requestId"]
        action = message["action"]

        if action == "ready"
          switch_view(dlg, @pending_view || "projects")
          resolve(dlg, request_id, "ok" => true)
          return
        end

        # Async-capable dispatch (BLG-17): the responder resolves the JS
        # promise whenever the handler's data lands. A handler that returns
        # DEFERRED will call it later (network GETs); everything else keeps
        # resolving inline, exactly as before.
        responder = ->(resp) { resolve(dlg, request_id, resp) }
        response = Callbacks.dispatch(action, message["params"] || {}, responder)
        resolve(dlg, request_id, response) unless response.equal?(Callbacks::DEFERRED)
      rescue StandardError => e
        Logging::Logger.error("dialog callback error: #{e.message}")
        resolve(dlg, request_id, "ok" => false, "error" => e.message)
      end
      private_class_method :handle_payload

      def parse_payload(payload)
        parsed = JSON.parse(payload.to_s)
        parsed.is_a?(Hash) ? parsed : {}
      rescue JSON::ParserError
        {}
      end
      private_class_method :parse_payload

      def resolve(dlg, request_id, response)
        json = JSON.generate(response)
        dlg.execute_script("window.__scanResolve(#{JSON.generate(request_id)}, #{json});")
      end
      private_class_method :resolve

      def switch_view(dlg, view)
        dlg.execute_script("window.__scanShowView(#{JSON.generate(view)});")
      end
      private_class_method :switch_view
    end
  end
end
