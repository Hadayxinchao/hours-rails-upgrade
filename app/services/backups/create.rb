require "digest"

module Backups
  # Dumps the primary database and uploads dump + manifest, then removes
  # backups beyond BACKUP_KEEP.
  #
  # The row counts and the dump come from the same snapshot: a repeatable-read
  # transaction exports it, counts inside it, and pg_dump --snapshot reads the
  # same data, so the restore check can compare counts exactly on a busy app.
  class Create
    def initialize(store: Backups.store, now: Time.now.utc)
      @store = store or raise Error, "No backup destination: set BACKUP_S3_BUCKET or BACKUP_DIR"
      @name = "hours-#{now.strftime('%Y%m%dT%H%M%SZ')}"
      @now = now
    end

    def call
      Dir.mktmpdir("hours-backup") do |dir|
        dump = File.join(dir, "#{@name}.dump")
        counts = dump_with_counts(dump)
        manifest = {
          name: @name, created_at: @now.iso8601, database: Postgres.config[:database],
          pg_dump: Postgres.version("pg_dump"), bytes: File.size(dump),
          sha256: Digest::SHA256.file(dump).hexdigest, tables: counts.size, rows: counts.values.sum, counts: counts
        }
        File.write(File.join(dir, "#{@name}.json"), JSON.pretty_generate(manifest))

        @store.upload("#{@name}.dump", dump)
        @store.upload("#{@name}.json", File.join(dir, "#{@name}.json")) # last: a manifest means the dump is complete
        prune
        manifest
      end
    end

    private

    def dump_with_counts(path)
      ActiveRecord::Base.connection_pool.with_connection do |connection|
        connection.transaction(isolation: :repeatable_read) do
          snapshot = connection.select_value("SELECT pg_export_snapshot()")
          counts = Postgres.counts(connection)
          Postgres.run!("pg_dump", "--format=custom", "--no-owner", "--no-privileges",
                        "--snapshot=#{snapshot}", "--file=#{path}")
          counts
        end
      end
    end

    def prune
      names = @store.list.filter_map { _1.delete_suffix(".json") if _1.end_with?(".json") }.sort
      (names - names.last(Backups.keep)).each do |old|
        @store.delete("#{old}.dump")
        @store.delete("#{old}.json")
      end
    end
  end
end
