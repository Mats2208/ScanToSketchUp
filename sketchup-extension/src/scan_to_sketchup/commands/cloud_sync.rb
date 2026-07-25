# frozen_string_literal: true

module ScanToSketchUp
  module Commands
    # Menu entry point for the cloud project list. Opens the HtmlDialog "cloud"
    # view, which lists the signed-in user's remote scans and imports them on
    # demand (download -> verify -> import, reusing the local pipeline).
    module CloudSync
      module_function

      def run
        require_relative "../ui/dialog"
        ScanToSketchUp::UI::Dialog.show("cloud")
      end
    end
  end
end
