# Nightly backup (config/recurring.yml). A failure raises, so it shows up in
# error tracking and as a failed job.
class DatabaseBackupJob < ApplicationJob
  queue_as :backups

  def perform
    manifest = Backups::Create.new.call
    Rails.logger.info("[backup] #{manifest[:name]}: #{manifest[:tables]} tables, #{manifest[:rows]} rows, #{manifest[:bytes]} bytes")
  end
end
