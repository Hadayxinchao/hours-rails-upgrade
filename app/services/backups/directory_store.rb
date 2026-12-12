require "fileutils"

module Backups
  # Backups in a local directory (BACKUP_DIR): for development, or a mounted
  # volume that something else copies off the server.
  class DirectoryStore
    def initialize(dir)
      @dir = dir
      FileUtils.mkdir_p(dir)
    end

    def upload(key, path) = FileUtils.cp(path, File.join(@dir, key))

    def download(key, path)
      source = File.join(@dir, key)
      raise Error, "#{key} not found" unless File.exist?(source)

      FileUtils.cp(source, path)
    end

    def list = Dir.children(@dir).sort

    def delete(key) = FileUtils.rm_f(File.join(@dir, key))
  end
end
