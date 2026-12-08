require "zlib"

module Ai
  # Local, deterministic embeddings for short payer names: signed feature
  # hashing of character trigrams and whole words, L2-normalised. Trigrams
  # make "ACME SOFTWARE" close to "ACME SOFTWARES FRANCE" and to "ACMESOFT",
  # which is what bank remitter names look like. No network, no API key,
  # stable across runs, so search and tests are reproducible.
  #
  # The interface (DIMENSIONS, .embed) is the seam for a hosted embedding
  # model: change DIMENSIONS, migrate the column, re-embed payer_aliases.
  # Floats are fine here: these are similarity scores, never money.
  module Embedder
    DIMENSIONS = 256

    module_function

    def embed(text)
      vector = Array.new(DIMENSIONS, 0.0)
      features(text.to_s).each do |feature, weight|
        index = Zlib.crc32(feature) % DIMENSIONS
        vector[index] += (Zlib.crc32("sign:#{feature}").even? ? 1.0 : -1.0) * weight
      end
      normalize(vector)
    end

    def features(text)
      words = PayerAliases.normalize(text).split
      grams = words.flat_map { |word| "##{word}#".chars.each_cons(3).map(&:join) }
      grams.map { |gram| [ "g:#{gram}", 1.0 ] } + words.map { |word| [ "w:#{word}", 2.0 ] }
    end

    def normalize(vector)
      norm = Math.sqrt(vector.sum { |x| x * x })
      return vector.tap { |v| v[0] = 1.0 } if norm.zero? # cosine distance is undefined for a zero vector

      vector.map { |x| (x / norm).round(6) }
    end
  end
end
