module Backups
  # Backups in an S3-compatible bucket: AWS S3, Cloudflare R2, Backblaze B2,
  # MinIO. Use a bucket only for backups, with its own write-only-ish key and
  # versioning or object lock if the provider has it.
  class S3Store
    def initialize(bucket:, prefix: "hours/", client: nil)
      @bucket = bucket
      @prefix = prefix
      @client = client || build_client
    end

    def upload(key, path)
      File.open(path, "rb") { |file| @client.put_object(bucket: @bucket, key: @prefix + key, body: file) }
    end

    def download(key, path)
      @client.get_object(bucket: @bucket, key: @prefix + key, response_target: path)
    rescue Aws::S3::Errors::NoSuchKey
      raise Error, "#{key} not found"
    end

    def list
      @client.list_objects_v2(bucket: @bucket, prefix: @prefix).flat_map { |page| page.contents.map { _1.key.delete_prefix(@prefix) } }.sort
    end

    def delete(key) = @client.delete_object(bucket: @bucket, key: @prefix + key)

    private

    def build_client
      require "aws-sdk-s3"
      options = { region: ENV.fetch("BACKUP_S3_REGION", "auto"),
                  access_key_id: ENV["BACKUP_S3_ACCESS_KEY_ID"], secret_access_key: ENV["BACKUP_S3_SECRET_ACCESS_KEY"] }
      options.merge!(endpoint: ENV["BACKUP_S3_ENDPOINT"], force_path_style: true) if ENV["BACKUP_S3_ENDPOINT"].present?
      Aws::S3::Client.new(**options.compact)
    end
  end
end
