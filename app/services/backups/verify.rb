require "digest"

module Backups
  # The restore drill: downloads the newest backup, checks its checksum,
  # restores it into a scratch database on the same server, compares every
  # table's row count with the manifest, and drops the scratch database.
  # Raises Backups::Error on any difference (a failed job reaches error
  # tracking).
  class Verify
    Result = Struct.new(:name, :tables, :rows, :seconds, keyword_init: true)

    def initialize(store: Backups.store, name: nil)
      @store = store or raise Error, "No backup destination: set BACKUP_S3_BUCKET or BACKUP_DIR"
      @name = name
    end

    def call
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      name = @name || latest or raise Error, "No backups found"
      Dir.mktmpdir("hours-restore") do |dir|
        manifest = download_manifest(name, dir)
        dump = File.join(dir, "#{name}.dump")
        @store.download("#{name}.dump", dump)
        check_checksum!(dump, manifest)
        restored = restore_and_count(dump)
        compare!(manifest["counts"], restored)
        Result.new(name: name, tables: restored.size, rows: restored.values.sum,
                   seconds: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1))
      end
    end

    private

    def latest
      @store.list.select { _1.end_with?(".json") }.max&.delete_suffix(".json")
    end

    def download_manifest(name, dir)
      path = File.join(dir, "#{name}.json")
      @store.download("#{name}.json", path)
      JSON.parse(File.read(path))
    end

    def check_checksum!(dump, manifest)
      actual = Digest::SHA256.file(dump).hexdigest
      raise Error, "#{manifest['name']}: checksum mismatch (#{actual} != #{manifest['sha256']})" unless actual == manifest["sha256"]
    end

    def restore_and_count(dump)
      scratch = "hours_restore_check_#{SecureRandom.hex(4)}"
      connection = ActiveRecord::Base.connection
      connection.execute("CREATE DATABASE #{connection.quote_table_name(scratch)}")
      Postgres.run!("pg_restore", "--no-owner", "--no-privileges", "--exit-on-error", "--dbname=#{scratch}", dump, database: scratch)
      count_in(scratch)
    ensure
      connection&.execute("DROP DATABASE IF EXISTS #{connection.quote_table_name(scratch)} WITH (FORCE)") if scratch
    end

    def count_in(database)
      pg = PG.connect(**pg_params, dbname: database)
      Postgres.counts(Adapter.new(pg))
    ensure
      pg&.close
    end

    def pg_params
      config = Postgres.config
      { host: config[:host], port: config[:port], user: config[:username], password: config[:password] }.compact
    end

    def compare!(expected, actual)
      differences = (expected.keys | actual.keys).sort.filter_map do |table|
        "#{table}: #{expected[table].inspect} in manifest, #{actual[table].inspect} restored" if expected[table] != actual[table]
      end
      raise Error, "Restore check failed:\n#{differences.first(20).join("\n")}" if differences.any?
    end

    # The two calls Postgres.counts needs, over a plain PG connection to the
    # scratch database (Active Record stays on the app's database).
    Adapter = Struct.new(:pg) do
      def select_rows(sql) = pg.exec(sql).values

      def select_value(sql) = pg.exec(sql).getvalue(0, 0)

      def quote_column_name(name) = pg.quote_ident(name)
    end
  end
end
