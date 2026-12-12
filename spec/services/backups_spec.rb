# Real pg_dump / pg_restore against the test database, so this runs outside
# the wrapping test transaction (js: true → deletion strategy).
describe "Database backups", js: true do
  let(:dir) { Dir.mktmpdir("backups-spec") }
  let(:store) { Backups::DirectoryStore.new(dir) }
  let(:subdomain) { generate(:subdomain) }

  before do
    create(:account_with_schema, subdomain: subdomain)
    Apartment::Tenant.switch(subdomain) { create_list(:hour, 3) }
  end

  after { FileUtils.rm_rf(dir) }

  def scratch_databases
    ActiveRecord::Base.connection.select_values("SELECT datname FROM pg_database WHERE datname LIKE 'hours_restore_check_%'")
  end

  it "dumps every schema with a manifest of row counts, and the restore check matches them" do
    manifest = Backups::Create.new(store: store, now: Time.utc(2026, 12, 12, 2, 30)).call

    expect(store.list).to eq %w[hours-20261212T023000Z.dump hours-20261212T023000Z.json]
    expect(manifest[:counts]).to include("#{subdomain}.hours" => 3, "public.accounts" => Account.count)
    expect(manifest[:sha256]).to match(/\A\h{64}\z/)

    result = Backups::Verify.new(store: store).call

    expect(result).to have_attributes(name: "hours-20261212T023000Z", tables: manifest[:tables], rows: manifest[:rows])
    expect(scratch_databases).to be_empty
  end

  it "fails the check when a restored table doesn't match the manifest" do
    Backups::Create.new(store: store).call
    manifest_path = Dir[File.join(dir, "*.json")].first
    manifest = JSON.parse(File.read(manifest_path))
    manifest["counts"]["#{subdomain}.hours"] = 4
    File.write(manifest_path, manifest.to_json)

    expect { Backups::Verify.new(store: store).call }
      .to raise_error(Backups::Error, /#{subdomain}\.hours: 4 in manifest, 3 restored/)
    expect(scratch_databases).to be_empty
  end

  it "fails the check on a damaged dump before restoring anything" do
    Backups::Create.new(store: store).call
    File.open(Dir[File.join(dir, "*.dump")].first, "r+b") { |f| f.seek(200) && f.write("xx") }

    expect { Backups::Verify.new(store: store).call }.to raise_error(Backups::Error, /checksum mismatch/)
  end

  it "restores a backup over the database, all or nothing" do
    manifest = Backups::Create.new(store: store, now: Time.utc(2026, 12, 12)).call
    Apartment::Tenant.switch(subdomain) { create(:hour) }

    Backups::Restore.new(name: manifest[:name], store: store).call

    expect(Apartment::Tenant.switch(subdomain) { Hour.count }).to eq 3
  end

  it "won't restore a damaged dump" do
    manifest = Backups::Create.new(store: store).call
    File.open(File.join(dir, "#{manifest[:name]}.dump"), "r+b") { |f| f.seek(200) && f.write("xx") }

    expect { Backups::Restore.new(name: manifest[:name], store: store).call }.to raise_error(Backups::Error, /not restoring/)
  end

  it "keeps the newest BACKUP_KEEP backups" do
    stub_const("ENV", ENV.to_h.merge("BACKUP_KEEP" => "2"))
    3.times { |i| Backups::Create.new(store: store, now: Time.utc(2026, 12, 10 + i)).call }

    expect(store.list).to eq %w[hours-20261211T000000Z.dump hours-20261211T000000Z.json
                                hours-20261212T000000Z.dump hours-20261212T000000Z.json]
  end
end

describe Backups::S3Store do
  let(:client) { Aws::S3::Client.new(stub_responses: true) }
  let(:store) { described_class.new(bucket: "backups", prefix: "hours/", client: client) }

  before { require "aws-sdk-s3" }

  it "keeps everything under its prefix" do
    client.stub_responses(:list_objects_v2, contents: [{ key: "hours/hours-1.json" }, { key: "hours/hours-1.dump" }])
    Tempfile.create { |f| store.upload("hours-1.dump", f.path) }

    expect(client.api_requests.first).to include(operation_name: :put_object)
    expect(client.api_requests.first[:params]).to include(bucket: "backups", key: "hours/hours-1.dump")
    expect(store.list).to eq %w[hours-1.dump hours-1.json]
  end
end

describe "Backup schedule" do
  def recurring(env)
    stub_const("ENV", ENV.to_h.merge(env))
    YAML.safe_load(ERB.new(File.read(Rails.root.join("config/recurring.yml"))).result, aliases: true)["production"]
  end

  it "runs a nightly backup and a weekly restore check only when a destination is set" do
    expect(recurring("BACKUP_S3_BUCKET" => "", "BACKUP_DIR" => "").keys).not_to include("database_backup")
    expect(recurring("BACKUP_S3_BUCKET" => "b")).to include(
      "database_backup" => hash_including("class" => "DatabaseBackupJob", "schedule" => "every day at 2:30am"),
      "backup_restore_check" => hash_including("class" => "BackupVerifyJob")
    )
  end
end
