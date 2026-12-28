require "html"

module Potluck
  # A model's text as HTML. Everything is escaped first, and only the few tags made here are added, so the text cannot
  # bring a tag, a script or an image of its own.
  module Markdown
    def self.render(text : String) : String
      String.build { |io| Page.new(io).write(text.lines) }
    end

    private class Page
      @list : String? = nil

      def initialize(@io : IO)
        @paragraph = [] of String
      end

      def write(lines : Array(String)) : Nil
        code = nil.as(Array(String)?)
        language = ""
        lines.each do |line|
          if line.lstrip.starts_with?("```")
            code ? fence(code, language) : flush
            language = line.lstrip.lchop("```").strip
            code = code ? nil : [] of String
          elsif code
            code << line
          else
            block(line)
          end
        end
        fence(code, language) if code # a block that was cut off
        flush
      end

      private def fence(lines : Array(String), language : String) : Nil
        @io << "<div class=\"code\"><div><span>" << (language.matches?(/\A[\w+#.-]{1,20}\z/) ? HTML.escape(language) : "code")
        @io << "</span><button type=\"button\" class=\"btn btn-ghost btn-xs\" data-copy-code>Copy</button></div><pre><code>"
        @io << HTML.escape(lines.join('\n')) << "</code></pre></div>"
      end

      private def block(line : String) : Nil
        case line
        when /\A(\#{1,6})\s+(.+)\z/
          flush
          level = {$1.size + 2, 6}.min # the page has its own first headings
          @io << "<h" << level << '>' << inline($2) << "</h" << level << '>'
        when /\A\s*[-*+]\s+(.+)\z/
          item("ul", $1)
        when /\A\s*\d{1,9}[.)]\s+(.+)\z/
          item("ol", $1)
        when /\A\s*\z/
          flush
        else
          end_list
          @paragraph << inline(line)
        end
      end

      private def item(kind : String, text : String) : Nil
        end_paragraph
        if @list != kind
          end_list
          @io << '<' << kind << '>'
          @list = kind
        end
        @io << "<li>" << inline(text) << "</li>"
      end

      private def flush : Nil
        end_paragraph
        end_list
      end

      private def end_paragraph : Nil
        return if @paragraph.empty?
        @io << "<p>" << @paragraph.join("<br>") << "</p>"
        @paragraph.clear
      end

      private def end_list : Nil
        @list.try { |kind| @io << "</" << kind << '>' }
        @list = nil
      end

      # Code first: what is inside it stays as it is.
      private def inline(text : String) : String
        parts = text.split('`')
        whole = parts.size.odd?
        parts.map_with_index { |part, index|
          next "<code>#{HTML.escape(part)}</code>" if index.odd? && (whole || index < parts.size - 1)
          index.odd? ? "`#{marks(HTML.escape(part))}" : marks(HTML.escape(part))
        }.join
      end

      # On escaped text: a link's address can hold no quote, and only http and https are links.
      private def marks(text : String) : String
        text = text.gsub(/\*\*([^*]+)\*\*/) { "<strong>#{$1}</strong>" }
        text = text.gsub(/(?<![\w*])\*([^*\s][^*]*)\*(?![\w*])/) { "<em>#{$1}</em>" }
        text.gsub(/(!?)\[([^\]]+)\]\((https?:\/\/[^\s()<>&"']+(?:&amp;[^\s()<>&"']+)*)\)/) do
          %(<a href="#{$3}" rel="noopener noreferrer nofollow" target="_blank">#{$2}</a>)
        end
      end
    end
  end
end
