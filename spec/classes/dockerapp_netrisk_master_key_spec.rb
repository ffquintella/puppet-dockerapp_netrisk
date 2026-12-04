# frozen_string_literal: true

require 'spec_helper'

# The credential master key (NetRisk S57, T407): one Puppet-managed file,
# mounted read-only into the api, console and backgroundjobs containers, never
# the website, and never an environment variable.
describe 'dockerapp_netrisk' do
  let(:node) { 'node1.test.com' }

  test_on = {
    supported_os: [
      { 'operatingsystem' => 'Debian', 'operatingsystemrelease' => ['10'] },
    ],
  }

  key = 'Yy8OaM3jVQKDe+gRZtnGdS1rWpXlHu7cIbA4FkNPqT0='
  key_file = '/srv/application-config/nettest/secrets/master.key'
  key_mount = "#{key_file}:/var/netrisk/NRServer/secrets/master.key:ro"
  api_key_file = '/srv/application-data/nettest/api/appdata/NRServer/secrets/master.key'
  script = '/srv/scripts/nettest/master-key.sh'

  base = {
    service_name: 'nettest',
    version: '1.4.1',
    db_server: 'testedb',
    plugin_sync_enabled: false,
    db_password: sensitive('testepwd'),
    api_ssl_cert_file: '/sslfile.pfx',
    api_ssl_cert_pwd: sensitive('123'),
    idp_certificate: '/api.pem',
    sp_certificate_file: '/sp.pfx',
    sp_certificate_pwd: sensitive('123'),
    website_ssl_cert_file: '/ws_sslfile.pfx',
    website_ssl_cert_pwd: sensitive('1234'),
    enable_saml: false,
  }

  on_supported_os(test_on).each do |_os, os_facts1|
    let(:facts) { os_facts1 }

    context 'without secret_master_key (adopt or generate once)' do
      let(:params) { base }

      it { is_expected.to compile }

      it {
        is_expected.to contain_file('/srv/application-config/nettest/secrets').with(
          ensure: 'directory', owner: 7070, group: 7070, mode: '0700',
        )
      }

      it { is_expected.to contain_file(script).with(ensure: 'file', owner: 'root', mode: '0700') }

      # Runs once and adopts the API's existing key before ever generating one.
      it {
        is_expected.to contain_exec('netrisk-master-key-init').with(
          command: "#{script} init '#{api_key_file}' '#{key_file}' '7070' 'true'",
          creates: key_file,
          umask: '0077',
          logoutput: false,
        )
      }

      # No content is managed: Puppet never writes or replaces this key.
      it {
        is_expected.to contain_file(key_file).with(
          ensure: 'file',
          owner: 7070,
          group: 7070,
          mode: '0600',
          replace: false,
          show_diff: false,
          backup: false,
          content: nil,
          require: 'Exec[netrisk-master-key-init]',
        )
      }

      # The mount point's parents exist, owned by the container user, before Docker mounts.
      ['api', 'console', 'backgroundjobs'].each do |c|
        it { is_expected.to contain_file("/srv/application-data/nettest/#{c}/appdata/NRServer").with(ensure: 'directory', owner: 7070) }
        it {
          is_expected.to contain_file("/srv/application-data/nettest/#{c}/appdata/NRServer/secrets").with(
            ensure: 'directory', owner: 7070, mode: '0700', before: "File[#{key_file}]",
          )
        }
      end

      # A key file change restarts the containers that read it at start.
      it {
        is_expected.to contain_dockerapp__run('nettest_api').with(
          subscribe: ['File[/srv/application-config/nettest/api/certs/idp.pem]', "File[#{key_file}]"],
        )
      }
      it { is_expected.to contain_dockerapp__run('nettest_console').with(subscribe: "File[#{key_file}]") }
      it { is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(subscribe: "File[#{key_file}]") }

      # Read-only, on top of the appdata mount, in the three containers that use it.
      it {
        is_expected.to contain_dockerapp__run('nettest_api').with(volumes: [
                                                                   '/srv/application-config/nettest/api/certs/api.pfx:/netrisk/api.pfx',
                                                                   '/srv/application-config/nettest/api/certs/idp.pem:/netrisk/idp.pem',
                                                                   '/srv/application-config/nettest/api/certs/sp.pfx:/netrisk/sp.pfx',
                                                                   '/srv/application-log/nettest/api:/var/log/netrisk',
                                                                   '/srv/application-data/nettest/api/plugins:/netrisk/Plugins',
                                                                   '/srv/application-data/nettest/api/appdata:/var/netrisk',
                                                                   key_mount,
                                                                 ])
      }
      it {
        is_expected.to contain_dockerapp__run('nettest_console').with(volumes: [
                                                                       '/srv/application-data/nettest/backups:/backups',
                                                                       '/srv/application-log/nettest/console:/var/log/netrisk',
                                                                       '/srv/application-data/nettest/console/appdata:/var/netrisk',
                                                                       key_mount,
                                                                     ])
      }
      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(volumes: [
                                                                              '/srv/application-data/nettest/backups:/backups',
                                                                              '/srv/application-log/nettest/backgroundjobs:/var/log/netrisk',
                                                                              '/srv/application-data/nettest/backgroundjobs/appdata:/var/netrisk',
                                                                              key_mount,
                                                                              '/srv/application-data/nettest/backgroundjobs/plugins:/netrisk/Plugins',
                                                                            ])
      }
      # Never the website: neither the mount nor the managed flag.
      it {
        is_expected.to contain_dockerapp__run('nettest_website').with(volumes: [
                                                                       '/srv/application-config/nettest/website/certs/website.pfx:/netrisk/website.pfx',
                                                                       '/srv/application-log/nettest/website:/var/log/netrisk',
                                                                     ])
      }
      it {
        is_expected.to contain_dockerapp__run('nettest_website').with(environments: [
                                                                       'FACTER_DBSERVER=testedb',
                                                                       'FACTER_DBUSER=netrisk',
                                                                       'FACTER_DBPORT=3306',
                                                                       'FACTER_DBPASSWORD=testepwd',
                                                                       'FACTER_DBSCHEMA=netrisk',
                                                                       'FACTER_NETRISK_URL=https://node1.test.com:5443',
                                                                       'FACTER_SERVER_LOGGING=Information',
                                                                       'FACTER_EMAIL_FROM=netrisk@mail.com',
                                                                       'FACTER_EMAIL_SERVER=localhost',
                                                                       'FACTER_EMAIL_PORT=25',
                                                                       'FACTER_SERVER_CERTIFICATE_FILE=/netrisk/website.pfx',
                                                                       'FACTER_SERVER_CERTIFICATE_PWD=1234',
                                                                       'FACTER_WEBSITE_PROTOCOL=https',
                                                                       'FACTER_WEBSITE_HOST=node1.test.com',
                                                                       'FACTER_WEBSITE_PORT=443',
                                                                       'FACTER_SERVER_HTTPS_PORT=443',
                                                                       'FACTER_ENABLE_SAML=false',
                                                                       'FACTER_NETRISK_USER=netrisk',
                                                                       'FACTER_NETRISK_UID=7070',
                                                                     ])
      }

      it { is_expected.not_to contain_file('/srv/application-data/nettest/website/appdata/NRServer') }
    end

    context 'with secret_master_key in Hiera (Hiera wins)' do
      let(:params) { base.merge(secret_master_key: sensitive(key)) }

      it { is_expected.to compile }

      # Written from the Sensitive value, never shown in a diff or kept in a filebucket.
      it {
        is_expected.to contain_file(key_file).with(
          ensure: 'file',
          content: sensitive(key),
          owner: 7070,
          group: 7070,
          mode: '0600',
          replace: true,
          show_diff: false,
          backup: false,
        )
      }

      # The first write is refused if it differs from the API's existing key;
      # the check compares files, so the key is never on a command line.
      it {
        is_expected.to contain_file(key_file).with(
          validate_cmd: "#{script} check '#{api_key_file}' '#{key_file}' %",
        )
      }

      it { is_expected.not_to contain_exec('netrisk-master-key-init') }

      it {
        is_expected.to contain_dockerapp__run('nettest_api').with(environments: [
                                                                   'FACTER_ENABLE_SAML=false',
                                                                   'FACTER_DBSERVER=testedb',
                                                                   'FACTER_DBUSER=netrisk',
                                                                   'FACTER_DBPORT=3306',
                                                                   'FACTER_DBPASSWORD=testepwd',
                                                                   'FACTER_DBSCHEMA=netrisk',
                                                                   'FACTER_NETRISK_URL=https://node1.test.com:5443',
                                                                   'FACTER_SERVER_LOGGING=Information',
                                                                   'FACTER_EMAIL_FROM=netrisk@mail.com',
                                                                   'FACTER_EMAIL_SERVER=localhost',
                                                                   'FACTER_EMAIL_PORT=25',
                                                                   'FACTER_SERVER_CERTIFICATE_FILE=/netrisk/api.pfx',
                                                                   'FACTER_SERVER_CERTIFICATE_PWD=123',
                                                                   'FACTER_WEBSITE_PROTOCOL=https',
                                                                   'FACTER_WEBSITE_HOST=node1.test.com',
                                                                   'FACTER_WEBSITE_PORT=443',
                                                                   'FACTER_NETRISK_USER=netrisk',
                                                                   'FACTER_NETRISK_UID=7070',
                                                                   'FACTER_IDP_NAME=SAML',
                                                                   'FACTER_IDP_ENTITY_ID=',
                                                                   'FACTER_IDP_SSO_SERVICE=',
                                                                   'FACTER_IDP_SSOUT_SERVICE=',
                                                                   'FACTER_IDP_ARTIFACT_RESOLVE_SRVC=',
                                                                   'FACTER_IDP_CERTIFICATE_FILE=/netrisk/idp.pem',
                                                                   'FACTER_SP_CERTIFICATE_FILE=/netrisk/sp.pfx',
                                                                   'FACTER_SP_CERTIFICATE_PWD=123',
                                                                   'FACTER_SECRET_MASTER_KEY_MANAGED=true',
                                                                 ])
      }
    end

    context 'with secret_master_key without its padding' do
      let(:params) { base.merge(secret_master_key: sensitive(key.chomp('='))) }

      it { is_expected.to compile.and_raise_error(%r{secret_master_key must be the base64 encoding of exactly 32 bytes}) }
    end

    context 'when the API runs on another host' do
      let(:params) { base.merge(enable_api: false) }

      # No API key to adopt here, so the exec is told not to generate one.
      it {
        is_expected.to contain_exec('netrisk-master-key-init').with(
          command: "#{script} init '#{api_key_file}' '#{key_file}' '7070' 'false'",
        )
      }
      it { is_expected.not_to contain_file('/srv/application-data/nettest/api/appdata/NRServer') }
      it { is_expected.to contain_file('/srv/application-data/nettest/console/appdata/NRServer/secrets') }
    end

    context 'on a website-only host' do
      let(:params) { base.merge(enable_api: false, enable_console: false, enable_backgroundjobs: false) }

      it { is_expected.to compile }
      it { is_expected.not_to contain_file(key_file) }
      it { is_expected.not_to contain_exec('netrisk-master-key-init') }
      it { is_expected.not_to contain_file('/srv/application-config/nettest/secrets') }
    end

    context 'with master_key_backup_dir' do
      let(:params) { base.merge(master_key_backup_dir: '/var/backups/netrisk-keys/') }

      it { is_expected.to contain_file('/var/backups/netrisk-keys').with(ensure: 'directory', owner: 'root', mode: '0700') }

      # A copy in the secrets backup set; the key never enters the catalog or a report.
      it {
        is_expected.to contain_file('/var/backups/netrisk-keys/nettest-master.key').with(
          ensure: 'file',
          source: key_file,
          owner: 'root',
          mode: '0600',
          show_diff: false,
          backup: false,
          content: nil,
          require: ["File[#{key_file}]", 'File[/var/backups/netrisk-keys]'],
        )
      }
    end

    context 'without master_key_backup_dir' do
      let(:params) { base }

      it { is_expected.not_to contain_file('/srv/application-data/nettest/backups/master.key') }
      it { is_expected.not_to contain_file('/var/backups/netrisk-keys/nettest-master.key') }
    end

    context 'with master_key_backup_dir beside the database backups' do
      let(:params) { base.merge(master_key_backup_dir: '/srv/application-data/nettest/backups/keys') }

      it { is_expected.to compile.and_raise_error(%r{master_key_backup_dir must be outside /srv/application-data}) }
    end

    context 'with master_key_backup_dir containing the database backups' do
      let(:params) { base.merge(master_key_backup_dir: '/srv') }

      it { is_expected.to compile.and_raise_error(%r{master_key_backup_dir must be outside /srv/application-data}) }
    end

    context 'with master_key_backup_dir escaping with ..' do
      let(:params) { base.merge(master_key_backup_dir: '/var/backups/../srv/application-data/x') }

      it { is_expected.to compile.and_raise_error(%r{master_key_backup_dir}) }
    end

    context 'with a relative master_key_backup_dir' do
      let(:params) { base.merge(master_key_backup_dir: 'backups/keys') }

      it { is_expected.to compile.and_raise_error(%r{master_key_backup_dir}) }
    end
  end
end
