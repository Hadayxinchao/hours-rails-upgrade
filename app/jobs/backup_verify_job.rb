# Weekly restore drill (config/recurring.yml): restores the newest backup into
# a scratch database and compares it with its manifest. Raises on any
# difference, so a backup that can't be restored is noticed within a week.
class BackupVerifyJob < ApplicationJob
  queue_as :backups

  def perform
    result = Backups::Verify.new.call
    Rails.logger.info("[backup] restore check passed for #{result.name}: #{result.tables} tables, #{result.rows} rows in #{result.seconds}s")
  end
end
