# frozen_string_literal: true

module DBF
  module Memo
    class Base
      BLOCK_HEADER_SIZE = 8
      BLOCK_SIZE = 512
      # Chunk size used when reading memo content from an IO whose total
      # size is unknown
      MEMO_READ_CHUNK = 64 * 1024

      def self.open(filename, version, max_size: nil)
        new(FileHandler.open_file(filename), version, max_size:)
      end

      # @param max_size [Integer, nil] bytes to read from each memo; longer
      #   memos are cut off. nil reads every memo in full.
      def initialize(data, version, max_size: nil)
        @data = data
        @version = version
        @max_size = max_size
      end

      def get(start_block)
        return nil unless start_block > 0

        build_memo start_block
      rescue RangeError
        # A corrupt memo pointer too large to seek to has no memo
        nil
      end

      def close
        @data.close && @data.closed?
      end

      def closed?
        @data.closed?
      end

      private

      attr_reader :data, :max_size

      # Bounds a memo length by max_size, when one is set
      def limit(length) # :nodoc:
        max_size && length > max_size ? max_size : length
      end

      # Clamp a memo length to the bytes the IO still holds, so a crafted
      # length field cannot force a huge read. IO objects without #size
      # cannot be clamped this way; read_memo bounds those reads instead.
      def clamp_length(length) # :nodoc:
        return length unless data.respond_to?(:size)

        remaining = data.size - data.pos
        length > remaining ? remaining : length
      end

      # Read up to length bytes of memo content. For an IO with a known size,
      # length is already clamped to what remains, so a single read suffices.
      # For a size-less IO, accumulate in chunks so a crafted length cannot
      # force one huge allocation; accumulation still stops at EOF.
      def read_memo(length) # :nodoc:
        return data.read(length) if data.respond_to?(:size)

        buffer = +''
        while length.positive? && (chunk = data.read([length, MEMO_READ_CHUNK].min))
          break if chunk.empty?

          buffer << chunk
          length -= chunk.bytesize
        end
        buffer
      end

      def offset(start_block) # :nodoc:
        start_block * block_size
      end

      def content_size(memo_size) # :nodoc:
        (memo_size - block_size) + BLOCK_HEADER_SIZE
      end

      def block_content_size # :nodoc:
        @block_content_size ||= block_size - BLOCK_HEADER_SIZE
      end

      def block_size # :nodoc:
        BLOCK_SIZE
      end
    end
  end
end
