module Potluck
  # The experts: parts of one model, each good at a topic. This chooses the one that a question is for.
  module Experts
    GENERAL = "general"

    # How much likelier than General an expert must be before a question goes to it, as a logarithm.
    MARGIN = 5.0

    # Compares the words of a question with the public examples of every expert, General's among them. Nothing else counts, so
    # anybody can repeat a choice from the examples.
    class Choice
      @weights = {} of String => Hash(String, Float64)
      @unseen = {} of String => Float64
      @known = Set(String).new

      def initialize(examples : Hash(String, Array(String)), @margin : Float64 = MARGIN)
        raise ArgumentError.new("General needs examples too") if examples[GENERAL]?.nil?
        counts = examples.transform_values { |texts| texts.flat_map { |text| Choice.words(text).to_a }.tally }
        counts.each_value { |words| @known.concat(words.keys) }
        counts.each do |expert, words|
          # How large a share of the expert's words this one is, so that long examples count no more than short ones.
          all = words.values.sum + SMOOTH * @known.size
          @weights[expert] = words.transform_values { |count| Math.log((count + SMOOTH) / all) }
          @unseen[expert] = Math.log(SMOOTH / all)
        end
      end

      SMOOTH = 0.1

      # The expert for this question: the likeliest one if it is clearly likelier than General, else General.
      def pick(question : String) : String
        found = scores(question)
        expert, score = found.max_by { |_, value| value }
        score - found[GENERAL] >= @margin ? expert : GENERAL
      end

      def scores(question : String) : Hash(String, Float64)
        words = Choice.words(question).select { |word| @known.includes?(word) }
        @weights.map { |expert, known| {expert, words.sum(0.0) { |word| known[word]? || @unseen[expert] }} }.to_h
      end

      # The different words of a text. Every number counts as the same word.
      def self.words(text : String) : Set(String)
        text.unicode_normalize(:nfkc).downcase.scan(/\p{L}[\p{L}\p{M}]*|\p{N}+/).map { |found| found[0][0].letter? ? found[0] : "0" }.to_set
      end
    end
  end
end
