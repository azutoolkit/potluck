module Potluck
  # A page from a template and its values. Without a template it is the empty body of a redirect.
  struct HtmlPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@template : String, @data : JSON::Any)
    end

    def self.none : HtmlPage
      new("", JSON::Any.new(nil))
    end

    def render_html : String
      return "" if @template.empty?
      view "potluck/#{@template}.jinja", @data.as_h.transform_values { |value| native(value) }
    end

    # Plain values all the way down: the template's filters and comparisons do not know `JSON::Any`.
    private def native(value : JSON::Any) : Crinja::Value
      case raw = value.raw
      when Hash  then Crinja::Value.new(raw.transform_values { |item| native(item) })
      when Array then Crinja::Value.new(raw.map { |item| native(item) })
      else            Crinja::Value.new(raw)
      end
    end
  end
end
