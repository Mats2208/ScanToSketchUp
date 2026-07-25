# frozen_string_literal: true

module ScanToSketchUp
  module Commands
    # Menu entry points for the cloud account. The actual login form lives in the
    # HtmlDialog "account" view; these commands just open it / sign out. Named
    # CloudAuth to avoid colliding with Cloud::Auth (the network layer).
    module CloudAuth
      module_function

      def run
        require_relative "../ui/dialog"
        ScanToSketchUp::UI::Dialog.show("account")
      end

      def sign_out
        require_relative "../cloud/auth"
        Cloud::Auth.logout
        ::UI.messagebox("Sesión de la nube cerrada.") if defined?(::UI)
      end
    end
  end
end
