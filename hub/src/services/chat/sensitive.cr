module Potluck
  # Whether a text may be about health, law, money or a personal crisis. Such questions stay on the hub's own server, because
  # whoever runs a member's computer can read what it gets.
  #
  # It adds up what each word says. docs/sensitive.md has the rule, how well it does, and where the words come from, and
  # trainer/experiments/sensitive/check.py makes them. When in doubt it says yes: also to a text it cannot read as English.
  module Sensitive
    LONGEST  = 25 # words that are looked at together
    SENTENCE = /[.!?;\n]+/
    WORD     = /\p{L}+(?:'\p{L}+)?/

    TABLE = begin
      lines = {{ read_file("#{__DIR__}/sensitive_words.tsv") }}
      lines.each_line.to_h { |line| word, _, weight = line.partition('\t'); {word, weight.to_f} }
    end

    def self.any?(texts : Enumerable(String)) : Bool
      texts.any? { |text| sensitive?(text) }
    end

    def self.sensitive?(text : String) : Bool
      score(text) > 0
    end

    # Every sentence counts by itself, so a sensitive one does not hide in a long text.
    def self.score(text : String) : Float64
      pieces = text.downcase.gsub('’', '\'').split(SENTENCE).flat_map { |part| part.scan(WORD).map(&.[0]).each_slice(LONGEST).to_a }
      pieces.max_of? { |words| of(words) } || -1.0
    end

    private def self.of(words : Array(String)) : Float64
      return 1.0 if words.count { |word| TABLE.has_key?(word) } * 2 < words.size # it cannot read this
      words.map { |word| feature(word) }.uniq!.sum(TABLE["="]) { |name| TABLE[name]? || 0.0 }
    end

    # An unknown word says something too: by its ending, as in "arthritis", or by being rare.
    private def self.feature(word : String) : String
      return word if TABLE.has_key?(word)
      ending = "~#{word.size > 3 ? word[-3..] : word}"
      TABLE.has_key?(ending) ? ending : "?"
    end
  end
end
