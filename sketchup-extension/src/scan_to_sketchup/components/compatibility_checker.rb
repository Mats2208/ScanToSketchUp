# frozen_string_literal: true

module ScanToSketchUp
  module Components
    # Compares a component's real dimensions against a proxy's measured
    # dimensions and reports how well they match. Pure Ruby, no SketchUp — the
    # numbers drive the "compatibility" panel and the tolerance warning before a
    # replace. We never deform the component to fit; this only *reports*.
    module CompatibilityChecker
      # Per-axis and aggregate comparison. Dimensions are [x, y, z] full extents
      # in meters: for a component that is [widthM, depthM, heightM]; for a proxy
      # that is dimensionsM.
      Comparison = Struct.new(
        :component_dims, :proxy_dims, :delta_m, :abs_delta_m,
        :percent, :max_abs_m, :max_percent, :within_tolerance, :tolerance_m,
        keyword_init: true
      )

      module_function

      def compare(component_dims, proxy_dims, tolerance_m)
        delta = component_dims.each_with_index.map { |c, i| c - proxy_dims[i] }
        abs = delta.map(&:abs)
        percent = proxy_dims.each_with_index.map do |p, i|
          p.zero? ? 0.0 : (delta[i] / p * 100.0)
        end
        max_abs = abs.max
        max_percent = percent.map(&:abs).max

        Comparison.new(
          component_dims: component_dims,
          proxy_dims: proxy_dims,
          delta_m: delta,
          abs_delta_m: abs,
          percent: percent,
          max_abs_m: max_abs,
          max_percent: max_percent,
          within_tolerance: max_abs <= tolerance_m,
          tolerance_m: tolerance_m
        )
      end

      # A compact Hash for the UI / callbacks response.
      def to_h(cmp)
        {
          "componentDims" => cmp.component_dims,
          "proxyDims" => cmp.proxy_dims,
          "deltaM" => cmp.delta_m.map { |d| round(d) },
          "absM" => round(cmp.max_abs_m),
          "percent" => round(cmp.max_percent),
          "withinTolerance" => cmp.within_tolerance,
          "toleranceM" => cmp.tolerance_m
        }
      end

      def round(value, digits = 4)
        value.round(digits)
      end
      private_class_method :round
    end
  end
end
