require "open3"

module Backups
  # Runs the Postgres client tools against the primary database. The password
  # goes through PGPASSWORD, never on the command line.
  module Postgres
    module_function

    def config
      ActiveRecord::Base.connection_db_config.configuration_hash
    end

    def env(database: config[:database])
      {
        "PGHOST" => config[:host].to_s, "PGPORT" => config[:port].to_s, "PGUSER" => config[:username].to_s,
        "PGPASSWORD" => config[:password].to_s, "PGDATABASE" => database.to_s
      }.reject { |_, v| v.empty? }
    end

    def run!(*command, database: config[:database])
      out, err, status = Open3.capture3(env(database: database), *command)
      raise Error, "#{command.first} failed: #{err.strip.presence || out.strip}" unless status.success?

      out
    end

    def version(tool) = run!(tool, "--version").strip

    # Exact row counts of every table in every schema (public and tenants).
    def counts(connection)
      tables = connection.select_rows(<<~SQL)
        SELECT table_schema, table_name FROM information_schema.tables
        WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')
        ORDER BY 1, 2
      SQL
      tables.to_h do |schema, table|
        quoted = "#{connection.quote_column_name(schema)}.#{connection.quote_column_name(table)}"
        ["#{schema}.#{table}", connection.select_value("SELECT count(*) FROM #{quoted}").to_i]
      end
    end
  end
end
