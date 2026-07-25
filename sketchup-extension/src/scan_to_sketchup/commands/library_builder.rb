# frozen_string_literal: true

require "json"
require "fileutils"
require "digest"
require "base64"
require_relative "../components/library"
require_relative "../components/metadata_reader"
require_relative "../components/cloud_component_cache"
require_relative "../geometry/coordinate_converter"
require_relative "../settings/settings"
require_relative "../cloud/client"
require_relative "../logging/logger"

module ScanToSketchUp
  module Commands
    # "Add Selection to Library": turns the selected groups / component instances
    # (e.g. the pieces of the company's combined equipment .skp) into a reusable
    # component library the palette can place. For each selection it saves a
    # standalone .skp, measures it, renders a thumbnail, and writes/updates the
    # index.json in the writable user library.
    #
    # Runs in the user's OWN model (their equipment file), not the scan model.
    module LibraryBuilder
      DICTIONARY = "ScanToSketchUp"

      module_function

      # destination: :cloud (write to the cloud cache + upload) or :local (write to
      # the local library, no upload). Defaults to cloud when signed in, else local.
      def add_selection(destination: nil)
        destination ||= signed_in? ? :cloud : :local
        destination = :local if destination == :cloud && !cloud_cache_dir

        model = Sketchup.active_model
        picks = model.selection.select do |e|
          e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        end

        if picks.empty?
          ::UI.messagebox("Seleccioná uno o más objetos (grupos o componentes) para agregar a la biblioteca.") if defined?(::UI)
          return
        end

        folder = target_folder(destination)
        FileUtils.mkdir_p(folder)

        model.start_operation("Add Selection to Library", true)
        begin
          entries = export_all(model, picks, folder)
          model.commit_operation
          merge_index(folder, entries)
          upload_to_cloud(entries, folder) if destination == :cloud
          Logging::Logger.info("library: added #{entries.length} component(s) to #{folder} (#{destination})")
          notify(entries, folder)
          entries
        rescue StandardError => e
          model.abort_operation
          Logging::Logger.error("add_selection failed: #{e.message}")
          ::UI.messagebox("No se pudo agregar a la biblioteca: #{e.message}") if defined?(::UI)
          nil
        end
      end

      # "Add Selection as Assembly": wraps the selection (>= 2 groups/instances)
      # into ONE container component that preserves each piece's relative
      # transform, and saves it as a single library entry (kind: "assembly").
      # Placed later it is one instance; the native Explode separates it back
      # into the original components.
      def add_selection_as_assembly(destination: nil, name: nil)
        destination ||= signed_in? ? :cloud : :local
        destination = :local if destination == :cloud && !cloud_cache_dir

        model = Sketchup.active_model
        picks = model.selection.select do |e|
          e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        end

        if picks.length < 2
          ::UI.messagebox("Seleccioná dos o más objetos (grupos o componentes) para guardarlos como conjunto.") if defined?(::UI)
          return
        end

        # Modal input BEFORE start_operation — a messagebox inside an open
        # operation is asking for trouble. :cancelled lets the UI distinguish a
        # deliberate cancel from a failure.
        name = ask_assembly_name(name)
        return :cancelled unless name

        folder = target_folder(destination)
        FileUtils.mkdir_p(folder)
        id = slug(name, existing_ids(folder))

        model.start_operation("Add Selection as Assembly", true)
        begin
          entry = export_assembly(model, picks, id, name, folder)
          model.commit_operation
          merge_index(folder, [entry])
          upload_to_cloud([entry], folder) if destination == :cloud
          Logging::Logger.info("library: added assembly #{id} to #{folder} (#{destination})")
          notify([entry], folder)
          [entry]
        rescue StandardError => e
          model.abort_operation
          Logging::Logger.error("add_selection_as_assembly failed: #{e.message}")
          ::UI.messagebox("No se pudo guardar el conjunto: #{e.message}") if defined?(::UI)
          nil
        end
      end

      def ask_assembly_name(name)
        return name.to_s.strip if name && !name.to_s.strip.empty?
        return "Conjunto" unless defined?(::UI) && ::UI.respond_to?(:inputbox)

        input = ::UI.inputbox(["Nombre del conjunto:"], ["Conjunto"], "Add Selection as Assembly")
        return nil unless input

        value = input[0].to_s.strip
        value.empty? ? nil : value
      end
      private_class_method :ask_assembly_name

      # Builds the container definition: one child instance per pick, positioned
      # relative to the assembly's bottom-center anchor so the container's local
      # origin matches originConvention "bottom-center". Children reference the
      # picks' own definitions, so Explode restores separate components.
      def export_assembly(model, picks, id, name, folder)
        instances = picks.map { |p| ensure_component(p) }

        bounds = Geom::BoundingBox.new
        instances.each { |inst| bounds.add(inst.bounds) }
        anchor = Geom::Point3d.new(bounds.center.x, bounds.center.y, bounds.min.z)
        base_t = Geom::Transformation.new(anchor)

        defn = model.definitions.add(name)
        instances.each do |inst|
          defn.entities.add_instance(inst.definition, base_t.inverse * inst.transformation)
        end

        # Temporary instance so the existing per-instance thumbnail capture
        # frames the whole assembly (it hides everything else, incl. the
        # overlapping originals, and restores the view after).
        thumb_rel = nil
        temp = model.entities.add_instance(defn, base_t)
        begin
          thumb_rel = capture_thumbnails(model, [temp], [id], folder)[temp.entityID]
        ensure
          temp.erase!
        end

        entry_for(defn, id: id, name: name, thumb_rel: thumb_rel, folder: folder,
                        kind: "assembly", origin: "bottom-center")
      end
      private_class_method :export_assembly

      # The library folder to write into for the chosen destination.
      def target_folder(destination)
        return cloud_cache_dir if destination == :cloud && cloud_cache_dir

        Settings.components_folder || Components::Library.user_components_dir
      end
      private_class_method :target_folder

      def signed_in?
        Settings.cloud_signed_in?
      end
      private_class_method :signed_in?

      def cloud_cache_dir
        return nil unless signed_in?

        Components::CloudComponentCache.current_cache_dir(Settings)
      end
      private_class_method :cloud_cache_dir

      # Uploads each new entry (metadata + .skp) to the cloud library. Best-effort:
      # a network failure leaves the local copy intact (logged, not raised).
      # Returns :ok / :failed.
      def upload_to_cloud(entries, folder)
        client = Cloud::Client.new
        entries.each do |entry|
          client.upload_component(cloud_meta(entry, folder))
          skp = entry["file"] && File.join(folder, entry["file"])
          next unless skp && File.file?(skp)

          bytes = File.binread(skp)
          client.upload_component_skp(entry["componentId"], bytes, Digest::SHA256.hexdigest(bytes))
        end
        :ok
      rescue StandardError => e
        Logging::Logger.warn("cloud upload de componentes falló: #{e.message}")
        :failed
      end
      private_class_method :upload_to_cloud

      # Converts a local index entry into the /v1/components metadata (id +
      # camelCase + inline base64 thumb).
      def cloud_meta(entry, folder)
        thumb_file = entry["thumb"] && File.join(folder, entry["thumb"])
        {
          "id" => entry["componentId"],
          "name" => entry["name"],
          "category" => entry["category"],
          "mountType" => entry["mountType"],
          "widthM" => entry["widthM"],
          "depthM" => entry["depthM"],
          "heightM" => entry["heightM"],
          "originConvention" => entry["originConvention"],
          "kind" => entry["kind"],
          "primitive" => entry["primitive"],
          "clearance" => entry["clearance"],
          "connections" => entry["connections"],
          "thumb" => thumb_data_uri(thumb_file)
        }.compact
      end
      private_class_method :cloud_meta

      def thumb_data_uri(path)
        return nil unless path && File.file?(path)

        "data:image/png;base64,#{Base64.strict_encode64(File.binread(path))}"
      end
      private_class_method :thumb_data_uri

      def export_all(model, picks, folder)
        used_ids = existing_ids(folder)
        instances = picks.map { |p| ensure_component(p) }
        ids = instances.map { |inst| slug(inst.definition.name, used_ids) }
        thumbs = capture_thumbnails(model, instances, ids, folder)

        instances.each_with_index.map do |inst, i|
          export_one(inst, ids[i], thumbs[inst.entityID], folder)
        end
      end
      private_class_method :export_all

      # A Group has no shared definition to save; convert it to a component first
      # (undoable, reverts if the user undoes the whole op). Instances are used
      # as-is.
      def ensure_component(entity)
        return entity if entity.is_a?(Sketchup::ComponentInstance)

        entity.to_component
      end
      private_class_method :ensure_component

      def export_one(instance, id, thumb_rel, folder)
        definition = instance.definition
        name = (definition.name.nil? || definition.name.empty? ? id : definition.name)
        entry_for(definition, id: id, name: name, thumb_rel: thumb_rel, folder: folder)
      end
      private_class_method :export_one

      # Saves +definition+ as <folder>/equipos/<id>.skp and builds its index
      # entry. Shared by single components and assemblies.
      def entry_for(definition, id:, name:, thumb_rel:, folder:, kind: nil, origin: nil)
        dims = dims_m(definition)
        mount = guess_mount(dims)
        category = "equipos"

        rel_skp = File.join(category, "#{id}.skp")
        abs_skp = File.join(folder, rel_skp)
        FileUtils.mkdir_p(File.dirname(abs_skp))
        definition.save_as(abs_skp)

        {
          "componentId" => id,
          "name" => name,
          "category" => category,
          "kind" => kind,
          "file" => rel_skp.tr("\\", "/"),
          "mountType" => mount,
          "widthM" => safe_dim(dims[0]),
          "depthM" => safe_dim(dims[1]),
          "heightM" => safe_dim(dims[2]),
          "originConvention" => origin || origin_for(mount),
          "thumb" => thumb_rel,
          "clearance" => {},
          "connections" => []
        }.compact
      end
      private_class_method :entry_for

      # Renders one thumbnail per instance by isolating it (hiding the others),
      # framing it, and writing a transparent PNG. Best-effort: a failure just
      # leaves that component without a thumbnail. View state is restored.
      def capture_thumbnails(model, instances, ids, folder)
        results = {}
        return results unless defined?(::Sketchup)

        thumbs_dir = File.join(folder, "thumbs")
        FileUtils.mkdir_p(thumbs_dir)
        view = model.active_view
        top = model.entities.select { |e| e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance) }
        prev_hidden = top.map { |e| [e, e.hidden?] }
        cam = view.camera
        saved = [cam.eye, cam.target, cam.up]

        instances.each_with_index do |inst, i|
          top.each { |e| e.hidden = (e != inst) }
          view.zoom([inst])
          rel = File.join("thumbs", "#{ids[i]}.png")
          view.write_image(filename: File.join(folder, rel), width: 240, height: 180,
                           antialias: true, transparent: true)
          results[inst.entityID] = rel.tr("\\", "/")
        rescue StandardError => e
          Logging::Logger.warn("thumbnail failed for #{ids[i]}: #{e.message}")
        end

        prev_hidden.each { |e, h| e.hidden = h }
        view.camera.set(saved[0], saved[1], saved[2])
        results
      end
      private_class_method :capture_thumbnails

      def dims_m(definition)
        b = definition.bounds
        cc = Geometry::CoordinateConverter
        [cc.inches_to_meters(b.width.to_f),
         cc.inches_to_meters(b.height.to_f),
         cc.inches_to_meters(b.depth.to_f)]
      end
      private_class_method :dims_m

      # Simple, editable heuristic: tall things stand on the floor; a piece that
      # is thin in one horizontal axis reads as wall-mounted; otherwise free.
      def guess_mount(dims)
        w, d, h = dims
        return "floor" if h >= w && h >= d
        return "wall" if [w, d].min <= 0.5 * [w, d].max

        "free"
      end
      private_class_method :guess_mount

      def origin_for(mount)
        case mount
        when "floor" then "bottom-center"
        when "wall" then "back-center"
        else "center"
        end
      end
      private_class_method :origin_for

      def slug(name, used)
        base = name.to_s.strip.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "")
        base = "component" if base.empty?
        id = base
        n = 1
        id = "#{base}_#{n += 1}" while used.include?(id)
        used << id
        id
      end
      private_class_method :slug

      def existing_ids(folder)
        index = File.join(folder, "index.json")
        return [] unless File.file?(index)

        data = JSON.parse(File.read(index))
        (data["components"] || []).map { |c| c["componentId"] }
      rescue StandardError
        []
      end
      private_class_method :existing_ids

      # Merges new entries into the folder's index.json (replacing same ids).
      def merge_index(folder, entries)
        index = File.join(folder, "index.json")
        existing = File.file?(index) ? (JSON.parse(File.read(index))["components"] || []) : []
        by_id = {}
        (existing + entries).each { |c| by_id[c["componentId"]] = c }
        File.write(index, JSON.pretty_generate("formatVersion" => "1.0.0", "components" => by_id.values))
      end
      private_class_method :merge_index

      def round(value)
        value.round(4)
      end
      private_class_method :round

      # Dimensions must be > 0 (a flat/2D selection yields 0 on one axis, which is
      # an invalid component). Clamp to a tiny positive minimum.
      MIN_DIM_M = 0.001
      def safe_dim(value)
        round([value.to_f, MIN_DIM_M].max)
      end
      private_class_method :safe_dim

      def notify(entries, folder)
        return unless defined?(::UI)

        names = entries.map { |e| "  - #{e['name']} (#{e['widthM']}×#{e['depthM']}×#{e['heightM']} m, #{e['mountType']})" }
        ::UI.messagebox("Agregados #{entries.length} componente(s) a la biblioteca:\n#{names.join("\n")}\n\nCarpeta: #{folder}")
      end
      private_class_method :notify
    end
  end
end
