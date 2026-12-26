# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe DBF::Database::Foxpro do
  let(:dbf_path) { fixture('foxprodb/FOXPRO-DB-TEST.DBC') }
  let(:db) { DBF::Database::Foxpro.new(dbf_path) }

  describe '#initialize' do
    describe 'when given a path to an existing dbc file' do
      it 'does not raise an error' do
        expect { DBF::Database::Foxpro.new dbf_path }.to_not raise_error
      end
    end

    describe 'when given a path to a non-existent dbf file' do
      it 'raises a DBF::FileNotFound error' do
        expect { DBF::Database::Foxpro.new 'x' }.to raise_error(DBF::FileNotFoundError, 'file not found: x')
      end
    end

    describe 'when given a path containing a null byte' do
      it 'raises DBF::FileNotFoundError' do
        expect { DBF::Database::Foxpro.new "x\x00y.dbc" }.to raise_error(DBF::FileNotFoundError, 'file not found: x?y.dbc')
      end
    end

    describe 'it loads the example db correctly' do
      it 'shows a correct list of tables' do
        expect(db.table_names.sort).to eq(%w[contacts calls setup types].sort)
      end
    end
  end

  describe '#respond_to?' do
    it 'returns true for valid table names' do
      expect(db.respond_to?(:contacts)).to be true
    end

    it 'returns false for invalid table names' do
      expect(db.respond_to?(:nonexistent)).to be false
    end
  end

  describe '#table' do
    describe 'when accessing related tables' do
      let(:db) { DBF::Database::Foxpro.new(dbf_path) }

      it 'loads an existing related table' do
        expect(db.contacts.record_count).to eq 5
      end

      it 'supports a long table field name' do
        expect(db.contacts.record(1).spouses_interests).to eq 'Tennis, golf'
      end

      it 'loads an existing related table with wrong filename casing' do
        expect(db.calls.record_count).to eq 16
      end
    end

    describe 'when the container supplies fewer long names than columns' do
      it 'falls back to the short column name instead of crashing' do
        table = DBF::Database::Table.new(fixture('foxprodb/contacts.dbf'), long_names: [])
        expect(table.columns).to_not be_empty
        expect(table.column_names).to all(be_a(String))
      end
    end

    describe 'when given max_memo_size' do
      it 'cuts off the memos of related tables' do
        notes = DBF::Database::Foxpro.new(dbf_path, max_memo_size: 5).contacts.filter_map(&:notes)
        expect(notes).to include(satisfy { |memo| memo.bytesize == 5 })
        expect(notes).to all(satisfy { |memo| memo.bytesize <= 5 })
      end
    end

    describe 'when a long name is not ASCII' do
      it 'uses the already decoded long name instead of decoding it again' do
        table = DBF::Database::Table.new(fixture('foxprodb/contacts.dbf'), long_names: %w[Café naïve])
        expect(table.column_names.first(3)).to eq %w[Café naïve LAST_NAME]
      end
    end

    describe 'repeated access to the same table' do
      it 'returns the same instance, holding one handle per related table' do
        first = db.contacts
        second = db.contacts
        expect(second).to be first
      end
    end

    describe 'when a .dbf file exists beside the container but is not listed in it' do
      # A minimal valid table: header, one 'X' character column, terminator.
      def orphan_bytes
        header = (+"\x03").b.ljust(32, "\x00")
        descriptor = 'X'.b.ljust(11, "\x00") + 'C'.b + ("\x00".b * 4) + [5, 0].pack('CC') + ("\x00".b * 14)
        header[4, 4] = [0].pack('V')
        header[8, 2] = [32 + descriptor.bytesize + 1].pack('v')
        header[10, 2] = [6].pack('v')
        header + descriptor + "\x0D".b
      end

      # A container listing no tables: header declaring no columns, no records.
      def empty_container_bytes
        header = (+"\x03").b.ljust(32, "\x00")
        header[8, 2] = [33].pack('v')
        header + "\x0D".b
      end

      it 'falls back to the short column names instead of crashing' do
        Dir.mktmpdir do |dir|
          File.binwrite(File.join(dir, 'container.dbc'), empty_container_bytes)
          File.binwrite(File.join(dir, 'orphan.dbf'), orphan_bytes)
          foxpro = DBF::Database::Foxpro.new(File.join(dir, 'container.dbc'))
          expect(foxpro.table_names).to be_empty

          table = foxpro.table('orphan')
          expect(table.column_names).to eq ['X']
          expect(table.record_count).to eq 0
        end
      end
    end
  end

  describe '.open' do
    it 'closes the database after the block returns' do
      database = nil
      DBF::Database::Foxpro.open(dbf_path) { |db| database = db }
      expect(database).to be_closed
    end

    it 'returns the database without a block' do
      database = DBF::Database::Foxpro.open(dbf_path)
      expect(database).to be_a(DBF::Database::Foxpro)
      database.close
    end
  end

  describe '#close' do
    it 'closes the container and the related tables opened from it' do
      db = DBF::Database::Foxpro.new dbf_path
      contacts = db.contacts
      db.close
      expect(db).to be_closed
      expect(contacts).to be_closed
    end

    it 'closes the container when no related tables were opened' do
      db = DBF::Database::Foxpro.new dbf_path
      db.close
      expect(db).to be_closed
    end

    it 'can be called more than once' do
      db = DBF::Database::Foxpro.new dbf_path
      db.contacts
      db.close
      expect { db.close }.to_not raise_error
      expect(db).to be_closed
    end
  end

  describe '#table_path' do
    it 'returns an absolute path' do
      expect(db.table_path('contacts')).to eq File.expand_path('spec/fixtures/foxprodb/contacts.dbf')
    end
  end

end
