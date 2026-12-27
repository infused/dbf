# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DBF::Memo::Dbase3 do
  describe '#get' do
    let(:block_size) { 512 }

    let(:fpt_data) do
      header = "\x00" * block_size
      content = "#{'x' * 100}\u001A\u0000" # terminator bytes stripped by gsub
      header + content + ("\x00" * (block_size - content.bytesize))
    end

    it 'reads memo bytes up to the terminator' do
      memo = described_class.new(StringIO.new(fpt_data), '83')
      expect(memo.get(1)).to eq('x' * 100)
    end

    it 'returns nil for start_block 0' do
      expect(described_class.new(StringIO.new(fpt_data), '83').get(0)).to be_nil
    end

    it 'reads the memo from an IO that responds to only #read, #seek, and #pos' do
      memo_text = 'y' * 1500
      io = SizelessIO.new(StringIO.new("#{"\x00" * block_size}#{memo_text}\u001A"))
      expect(described_class.new(io, '83').get(1)).to eq memo_text
    end

    it 'returns nil for a start block past the end of the file' do
      expect(described_class.new(StringIO.new(fpt_data), '83').get(2)).to be_nil
      expect(described_class.new(StringIO.new(fpt_data), '83').get(50)).to be_nil
    end

    it 'ends an unterminated memo that fills its last block at EOF' do
      data = "#{"\x00" * block_size}#{'y' * 1024}"
      expect(described_class.new(StringIO.new(data), '83').get(1)).to eq 'y' * 1024
    end

    it 'reads across multiple blocks until a short read terminates the loop' do
      memo_text = 'y' * 1500
      data = "#{"\x00" * block_size}#{memo_text}\u001A\u0000"
      io = StringIO.new(data)
      expect(described_class.new(io, '83').get(1)).to eq memo_text
    end

    it 'drops leftover bytes that follow the terminator in the same block' do
      data = "#{"\x00" * block_size}hello\u001A\u001A#{'z' * 505}"
      expect(described_class.new(StringIO.new(data), '83').get(1)).to eq 'hello'
    end
  end

  describe 'integration with the dBase III fixture' do
    let(:table) { DBF::Table.new fixture('dbase_83.dbf') }

    it 'reads memo content for a record with a non-blank memo' do
      record = table.each.find { |r| r&.desc && !r.desc.empty? }
      expect(record.desc).to be_a(String)
    end

    it 'handles records pointing at a missing memo block as nil/blank' do
      table = DBF::Table.new fixture('dbase_83_missing_memo.dbf')
      expect { table.each.to_a }.to_not raise_error
    end
  end
end
