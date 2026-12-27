# frozen_string_literal: true

module DBF
  module Memo
    class Dbase3 < Base
      def build_memo(start_block) # :nodoc:
        data.seek offset(start_block)
        # Stays nil for a start block past EOF, which has no memo. Some Rubies
        # (TruffleRuby) seek there instead of raising RangeError for a huge
        # pointer.
        memo_string = nil
        # A memo with no terminator ends at EOF, where read returns nil
        while (block = data.read(BLOCK_SIZE))
          # The memo ends at its 0x1A terminator; bytes after it in the same
          # block are leftovers, not memo text.
          text, terminator, = block.partition("\x1A")
          text = text.delete("\000")
          memo_string = (memo_string || +'') << text
          break if !terminator.empty? || text.size < BLOCK_SIZE || full?(memo_string)
        end
        max_size ? memo_string&.byteslice(0, max_size) : memo_string
      end

      private

      # A memo with no terminator runs to the end of the file, so stop
      # reading blocks once max_size bytes have been read.
      def full?(memo_string) # :nodoc:
        max_size && memo_string.bytesize >= max_size
      end
    end
  end
end
