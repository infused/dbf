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

    describe 'when given an ordinary table instead of a container' do
      it 'raises a DBF::Error naming the file' do
        expect { DBF::Database::Foxpro.new(fixture('dbase_03.dbf')) }
          .to raise_error(DBF::FileError, 'not a Visual FoxPro database container: dbase_03.dbf')
      end

      it 'closes the file' do
        opened = capture_opened_table
        expect { DBF::Database::Foxpro.new(fixture('dbase_03.dbf')) }.to raise_error(DBF::Error)
        expect(opened.call).to be_closed
      end
    end

    describe 'when reading the container fails' do
      it 'closes the file and passes the error on' do
        opened = capture_opened_table { |table| allow(table).to receive(:each).and_raise(Errno::EIO) }
        expect { DBF::Database::Foxpro.new(dbf_path) }.to raise_error(Errno::EIO)
        expect(opened.call).to be_closed
      end
    end

    # Yields the container table as Foxpro.new opens it; the returned lambda
    # gives the table afterwards.
    def capture_opened_table
      opened = nil
      allow(DBF::Table).to receive(:new).and_wrap_original do |original, *args, **options|
        opened = original.call(*args, **options)
        yield opened if block_given?
        opened
      end
      -> { opened }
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

    describe 'when the name differs in case from the one the container lists' do
      it 'keeps the long column names' do
        expect(db.table('CONTACTS').column_names).to eq db.contacts.column_names
      end

      it 'accepts a symbol' do
        expect(db.table(:contacts).column_names).to eq db.contacts.column_names
        expect(db.table(:Contacts).column_names).to eq db.contacts.column_names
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
      it 'returns a new table with its own IO on every call' do
        expect(db.contacts).to_not be db.contacts
      end

      it 'can read a record while enumerating the same table' do
        expected = db.contacts.map(&:attributes)
        # Refill the read buffer for every record, as a table larger than the
        # chunk size does, so a shared read position would skip or repeat rows
        stub_const('DBF::RecordIterator::CHUNK_SIZE', 1)

        rows = db.contacts.map do |contact|
          db.contacts.record(0)
          contact.attributes
        end
        expect(rows).to eq expected
      end

      it 'returns an open table after an earlier one was closed' do
        db.contacts.close
        expect(db.contacts.record(1).spouses_interests).to eq 'Tennis, golf'
      end

      it 'enumerates correctly while another thread reads through the same database' do
        expected = db.contacts.map(&:attributes)
        stub_const('DBF::RecordIterator::CHUNK_SIZE', 1)

        # Joining the reader inside the loop interleaves the two threads the
        # same way on every run
        rows = db.contacts.map do |contact|
          Thread.new { db.contacts.record(0) }.join
          contact.attributes
        end
        expect(rows).to eq expected
      end

      it 'does not keep unreferenced tables alive', if: RUBY_ENGINE == 'ruby' do
        opened = ObjectSpace::WeakMap.new
        # Open the tables in a thread so no reference survives on this stack
        Thread.new { 50.times { opened[db.contacts] = true } }.join
        # A WeakMap can go on listing collected keys until the next GC
        3.times { GC.start }
        expect(opened.size).to be < 50
      end
    end

    describe 'when a .dbf file exists beside the container but is not listed in it' do
      # A table file with the given 5-byte character columns and no records.
      def table_bytes(*names)
        descriptors = names.map { |name| [name, 'C', 5, 0].pack('a11 a x4 C C x14') }.join
        header_length = 32 + descriptors.bytesize + 1
        header = [3, 0, header_length, 1 + (5 * names.size)].pack('C x3 V v v x20')
        header + descriptors + "\x0D".b
      end

      # A container listing no tables
      def container_bytes
        table_bytes('OBJECTID', 'PARENTID', 'OBJECTTYPE', 'OBJECTNAME')
      end

      it 'falls back to the short column names instead of crashing' do
        Dir.mktmpdir do |dir|
          File.binwrite(File.join(dir, 'container.dbc'), container_bytes)
          File.binwrite(File.join(dir, 'orphan.dbf'), table_bytes('X'))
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
      tables = [db.contacts, db.contacts, db.calls]
      db.close
      expect(db).to be_closed
      expect(tables).to all(be_closed)
    end

    it 'closes the container when no related tables were opened' do
      db = DBF::Database::Foxpro.new dbf_path
      db.close
      expect(db).to be_closed
    end

    it 'prevents further tables from being opened' do
      db = DBF::Database::Foxpro.new dbf_path
      db.close
      expect { db.contacts }.to raise_error(DBF::Error, 'cannot open table contacts: the database is closed')
      expect { db.table('calls') }.to raise_error(DBF::Error, 'cannot open table calls: the database is closed')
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
