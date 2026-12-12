namespace :backup do
  desc "Dump the database to the backup destination (BACKUP_S3_BUCKET or BACKUP_DIR)"
  task create: :environment do
    manifest = Backups::Create.new.call
    puts "#{manifest[:name]}: #{manifest[:tables]} tables, #{manifest[:rows]} rows, #{manifest[:bytes]} bytes"
  end

  desc "Restore the newest backup (or NAME=hours-...) into a scratch database and compare row counts"
  task verify: :environment do
    result = Backups::Verify.new(name: ENV["NAME"]).call
    puts "OK #{result.name}: #{result.tables} tables, #{result.rows} rows restored and matched in #{result.seconds}s"
  end

  desc "List backups"
  task list: :environment do
    puts Backups.store.list.select { _1.end_with?(".dump") }
  end

  desc "Restore a backup over this database (all data replaced): NAME=hours-... CONFIRM=<database name>"
  task restore: :environment do
    name = ENV.fetch("NAME")
    database = Backups::Postgres.config[:database]
    abort "Refusing: set CONFIRM=#{database} to replace all data in #{database} with #{name}" unless ENV["CONFIRM"] == database

    manifest = Backups::Restore.new(name: name).call
    puts "Restored #{name} into #{database}: #{manifest['tables']} tables, #{manifest['rows']} rows"
  end

  desc "Download a backup for a manual restore: NAME=hours-... TO=/tmp"
  task fetch: :environment do
    name = ENV.fetch("NAME")
    to = File.join(ENV.fetch("TO", "."), "#{name}.dump")
    Backups.store.download("#{name}.dump", to)
    puts to
  end
end
