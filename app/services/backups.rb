# Postgres backups with a restore check (phase 2, step 6). Runbook:
# docs/ops/RUNBOOK.md. One custom-format pg_dump of the primary database
# (every tenant schema is in it) plus a JSON manifest with a checksum and the
# row count of every table, both taken from the same database snapshot.
module Backups
  class Error < StandardError; end

  module_function

  def store
    if ENV["BACKUP_S3_BUCKET"].present?
      S3Store.new(bucket: ENV["BACKUP_S3_BUCKET"], prefix: ENV.fetch("BACKUP_S3_PREFIX", "hours/"))
    elsif ENV["BACKUP_DIR"].present?
      DirectoryStore.new(ENV["BACKUP_DIR"])
    end
  end

  def configured? = store.present?

  def keep = Integer(ENV.fetch("BACKUP_KEEP", "14"))
end
