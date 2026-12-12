require "digest"

module Backups
  # Restores a backup over the app's own database, in one transaction
  # (all or nothing). Only for a real recovery, with traffic and jobs stopped;
  # the rake task asks for the database name as confirmation.
  class Restore
    def initialize(name:, store: Backups.store)
      @store = store or raise Error, "No backup destination: set BACKUP_S3_BUCKET or BACKUP_DIR"
      @name = name
    end

    def call
      Dir.mktmpdir("hours-restore") do |dir|
        manifest_path = File.join(dir, "#{@name}.json")
        dump = File.join(dir, "#{@name}.dump")
        @store.download("#{@name}.json", manifest_path)
        @store.download("#{@name}.dump", dump)
        manifest = JSON.parse(File.read(manifest_path))
        raise Error, "#{@name}: checksum mismatch, not restoring" unless Digest::SHA256.file(dump).hexdigest == manifest["sha256"]

        ActiveRecord::Base.connection_pool.disconnect!
        Postgres.run!("pg_restore", "--clean", "--if-exists", "--no-owner", "--no-privileges",
                      "--single-transaction", "--exit-on-error", "--dbname=#{Postgres.config[:database]}", dump)
        manifest
      end
    end
  end
end
