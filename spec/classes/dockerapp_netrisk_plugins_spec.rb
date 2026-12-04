# frozen_string_literal: true

require 'spec_helper'

# Plugin delivery to the API and plugin sync to the job host (NetRisk S57, T407).
describe 'dockerapp_netrisk' do
  let(:node) { 'node1.test.com' }

  test_on = {
    supported_os: [
      { 'operatingsystem' => 'Debian', 'operatingsystemrelease' => ['10'] },
    ],
  }

  sha = 'AB' * 32
  pin1 = Array.new(32, 'AB').join(':')
  pin2 = 'cd' * 32
  plugins_dir = '/srv/application-data/nettest/api/plugins'
  packages_dir = '/srv/application-data/nettest/api/plugin-packages'
  script = '/srv/scripts/nettest/plugin.sh'
  base_jobs_envs = [
    'FACTER_NETRISK_URL=https://node1.test.com:5443',
    'FACTER_DBSERVER=testedb',
    'FACTER_DBUSER=netrisk',
    'FACTER_DBPORT=3306',
    'FACTER_DBPASSWORD=testepwd',
    'FACTER_DBSCHEMA=netrisk',
    'FACTER_SERVER_LOGGING=Information',
    'FACTER_NETRISK_USER=netrisk',
    'FACTER_NETRISK_UID=7070',
    'FACTER_SECRET_MASTER_KEY_MANAGED=true',
  ]

  base = {
    service_name: 'nettest',
    version: '1.4.1',
    db_server: 'testedb',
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

  bastion = { 'source' => 'https://repo.example.com/BastionVaultPlugin-1.8.0.zip', 'version' => '1.8.0', 'sha256' => sha }

  on_supported_os(test_on).each do |_os, os_facts1|
    let(:facts) { os_facts1 }

    context 'with a plugin declared' do
      let(:params) { base.merge(plugin_sync_enabled: false, plugins: { 'BastionVaultPlugin' => bastion }) }

      it { is_expected.to compile }

      it { is_expected.to contain_file(packages_dir).with(ensure: 'directory', owner: 'root', mode: '0700') }
      it { is_expected.to contain_file(script).with(ensure: 'file', owner: 'root', mode: '0700') }

      # Downloaded with its checksum: Puppet refuses content that does not match.
      it {
        is_expected.to contain_file("#{packages_dir}/BastionVaultPlugin.zip").with(
          ensure: 'file',
          source: 'https://repo.example.com/BastionVaultPlugin-1.8.0.zip',
          checksum: 'sha256',
          checksum_value: sha.downcase,
          backup: false,
        )
      }

      # Extracted into its own versioned directory, then the API restarts.
      it {
        is_expected.to contain_exec('netrisk-plugin-install-BastionVaultPlugin').with(
          command: "#{script} install '#{packages_dir}/BastionVaultPlugin.zip' '#{sha.downcase}' '#{plugins_dir}' 'BastionVaultPlugin' '1.8.0' '7070'",
          unless: "#{script} installed '#{plugins_dir}' 'BastionVaultPlugin' '1.8.0' '#{sha.downcase}'",
          require: ["File[#{packages_dir}/BastionVaultPlugin.zip]", "File[#{script}]", "File[#{plugins_dir}]"],
          notify: 'Dockerapp::Run[nettest_api]',
        )
      }

      # Only superseded versions it installed (marker) are removed, then the API restarts.
      it {
        is_expected.to contain_exec('netrisk-plugin-prune-BastionVaultPlugin').with(
          command: "#{script} prune '#{plugins_dir}' 'BastionVaultPlugin' '1.8.0'",
          onlyif: "#{script} stale '#{plugins_dir}' 'BastionVaultPlugin' '1.8.0'",
          require: 'Exec[netrisk-plugin-install-BastionVaultPlugin]',
          notify: 'Dockerapp::Run[nettest_api]',
        )
      }

      # The plugins directory is never purged, so GUI uploads coexist.
      it { is_expected.to contain_file(plugins_dir).with(ensure: 'directory').without_purge.without_recurse }

      # The job host gets no plugin files from Puppet: only an empty, persistent directory.
      it { is_expected.to contain_file('/srv/application-data/nettest/backgroundjobs/plugins').with(ensure: 'directory', owner: 'netrisk').without_purge.without_recurse.without_source }
      it { is_expected.not_to contain_exec('netrisk-plugin-install-BastionVaultPlugin-backgroundjobs') }
      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          require: ['File[/srv/application-data/nettest/backgroundjobs/plugins]'],
        )
      }
    end

    context 'without plugins' do
      let(:params) { base }

      it { is_expected.not_to contain_file(script) }
      it { is_expected.not_to contain_file(packages_dir) }
      it { is_expected.not_to contain_exec('netrisk-plugin-install-BastionVaultPlugin') }
    end

    context 'with a plugin declared and the API disabled' do
      let(:params) { base.merge(enable_api: false, plugins: { 'BastionVaultPlugin' => bastion }) }

      it { is_expected.to compile }
      it { is_expected.not_to contain_exec('netrisk-plugin-install-BastionVaultPlugin') }
      it { is_expected.not_to contain_file("#{packages_dir}/BastionVaultPlugin.zip") }
    end

    context 'with a plugin without a sha256' do
      let(:params) { base.merge(plugins: { 'BastionVaultPlugin' => bastion.reject { |k, _| k == 'sha256' } }) }

      it { is_expected.to compile.and_raise_error(%r{plugins\['BastionVaultPlugin'\] needs sha256}) }
    end

    context 'with a malformed sha256' do
      let(:params) { base.merge(plugins: { 'BastionVaultPlugin' => bastion.merge('sha256' => 'abc') }) }

      it { is_expected.to compile.and_raise_error(%r{sha256 must be 64 hexadecimal characters}) }
    end

    context 'with an unknown plugin field' do
      let(:params) { base.merge(plugins: { 'BastionVaultPlugin' => bastion.merge('sha256sum' => sha) }) }

      it { is_expected.to compile.and_raise_error(%r{unknown field 'sha256sum'}) }
    end

    context 'with a plain http source' do
      let(:params) { base.merge(plugins: { 'BastionVaultPlugin' => bastion.merge('source' => 'http://repo.example.com/p.zip') }) }

      it { is_expected.to compile.and_raise_error(%r{source must be an https:// or puppet:/// URL or an absolute path}) }
    end

    context 'with a plugin name that is a path' do
      let(:params) { base.merge(plugins: { '../evil' => bastion }) }

      it { is_expected.to compile.and_raise_error(%r{must be a plugin name}) }
    end

    context 'with a version that is not a version' do
      let(:params) { base.merge(plugins: { 'BastionVaultPlugin' => bastion.merge('version' => "1.0'; rm -rf /") }) }

      it { is_expected.to compile.and_raise_error(%r{version must start with a digit}) }
    end

    # PLUGIN SYNC

    context 'with one certificate pin' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [pin1]) }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: base_jobs_envs + [
            'FACTER_PLUGIN_SYNC_URL=https://nettest_api:5443',
            "FACTER_PLUGIN_SYNC_API_CERT_SHA256=#{pin1}",
          ],
        )
      }
    end

    context 'with two certificate pins (renewal)' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [pin1, pin2]) }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: base_jobs_envs + [
            'FACTER_PLUGIN_SYNC_URL=https://nettest_api:5443',
            "FACTER_PLUGIN_SYNC_API_CERT_SHA256=#{pin1},#{pin2}",
          ],
        )
      }
    end

    context 'with a pin and MIA, the sync variables come before MIA' do
      let(:params) { base.merge(version: '2.50.0', plugin_sync_api_cert_sha256: [pin2], mia_mode: 'host') }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: base_jobs_envs + [
            'FACTER_PLUGIN_SYNC_URL=https://nettest_api:5443',
            "FACTER_PLUGIN_SYNC_API_CERT_SHA256=#{pin2}",
            'MIA_MODE=host',
            'MIA_REQUIRED=0',
          ],
        )
      }
    end

    context 'with a plugin_sync_url override' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [pin2], plugin_sync_url: 'https://nettest-api.internal:5443') }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: base_jobs_envs + [
            'FACTER_PLUGIN_SYNC_URL=https://nettest-api.internal:5443',
            "FACTER_PLUGIN_SYNC_API_CERT_SHA256=#{pin2}",
          ],
        )
      }
    end

    # The API and the job host both run here: no pin is an error, not a warning.
    context 'without a pin while the API runs on this host' do
      let(:params) { base }

      it { is_expected.to compile.and_raise_error(%r{plugin_sync_api_cert_sha256 is not set.*openssl x509 -noout -fingerprint -sha256.*plugin_sync_enabled => false}) }
    end

    context 'with plugin_sync_enabled false and no pin' do
      let(:params) { base.merge(plugin_sync_enabled: false) }

      it { is_expected.to compile }
      it { is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(environments: base_jobs_envs) }
    end

    context 'with plugin_sync_enabled false and a pin' do
      let(:params) { base.merge(plugin_sync_enabled: false, plugin_sync_api_cert_sha256: [pin1]) }

      it { is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(environments: base_jobs_envs) }
    end

    context 'with the job host disabled and no pin' do
      let(:params) { base.merge(enable_backgroundjobs: false) }

      it { is_expected.to compile }
    end

    # Same host: the default URL is the API container's name, not api_server.
    context 'same host with api_server resolving to the host' do
      let(:params) { base.merge(api_server: 'risks.example.com', plugin_sync_api_cert_sha256: [pin1]) }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: [
            'FACTER_NETRISK_URL=https://risks.example.com:5443',
            'FACTER_DBSERVER=testedb',
            'FACTER_DBUSER=netrisk',
            'FACTER_DBPORT=3306',
            'FACTER_DBPASSWORD=testepwd',
            'FACTER_DBSCHEMA=netrisk',
            'FACTER_SERVER_LOGGING=Information',
            'FACTER_NETRISK_USER=netrisk',
            'FACTER_NETRISK_UID=7070',
            'FACTER_SECRET_MASTER_KEY_MANAGED=true',
            'FACTER_PLUGIN_SYNC_URL=https://nettest_api:5443',
            "FACTER_PLUGIN_SYNC_API_CERT_SHA256=#{pin1}",
          ],
        )
      }
    end

    context 'same host with a custom api_port' do
      let(:params) { base.merge(api_port: 6443, plugin_sync_api_cert_sha256: [pin1]) }

      it { is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(environments: include('FACTER_PLUGIN_SYNC_URL=https://nettest_api:6443')) }
    end

    context 'without a pin while the API runs on another host' do
      let(:params) { base.merge(enable_api: false, api_server: 'api.example.com') }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: [
            'FACTER_NETRISK_URL=https://api.example.com:5443',
            'FACTER_DBSERVER=testedb',
            'FACTER_DBUSER=netrisk',
            'FACTER_DBPORT=3306',
            'FACTER_DBPASSWORD=testepwd',
            'FACTER_DBSCHEMA=netrisk',
            'FACTER_SERVER_LOGGING=Information',
            'FACTER_NETRISK_USER=netrisk',
            'FACTER_NETRISK_UID=7070',
            'FACTER_SECRET_MASTER_KEY_MANAGED=true',
            'FACTER_PLUGIN_SYNC_URL=https://api.example.com:5443',
          ],
        )
      }
    end

    # The sync variables go to the job host only.
    context 'pins never reach the api, console or website' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [pin1]) }

      it {
        is_expected.to contain_dockerapp__run('nettest_console').with(environments: [
                                                                       'FACTER_DBSERVER=testedb',
                                                                       'FACTER_DBUSER=netrisk',
                                                                       'FACTER_DBPORT=3306',
                                                                       'FACTER_DBPASSWORD=testepwd',
                                                                       'FACTER_DBSCHEMA=netrisk',
                                                                       'FACTER_SERVER_LOGGING=Information',
                                                                       'FACTER_NETRISK_USER=netrisk',
                                                                       'FACTER_NETRISK_UID=7070',
                                                                       'FACTER_SECRET_MASTER_KEY_MANAGED=true',
                                                                     ])
      }
    end

    context 'with three pins' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [pin1, pin2, pin2]) }

      it { is_expected.to compile.and_raise_error(%r{plugin_sync_api_cert_sha256}) }
    end

    context 'with no pins at all' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: []) }

      it { is_expected.to compile.and_raise_error(%r{plugin_sync_api_cert_sha256}) }
    end

    context 'with a pin that is not hexadecimal' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: ['zz' * 32]) }

      it { is_expected.to compile.and_raise_error(%r{plugin_sync_api_cert_sha256}) }
    end

    # 63 hex characters and a colon passes the length pattern but is not a SHA-256.
    context 'with a pin one hex digit short' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [('a' * 63) + ':']) }

      it { is_expected.to compile.and_raise_error(%r{is not a SHA-256 fingerprint}) }
    end

    context 'with an http:// plugin_sync_url' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [pin1], plugin_sync_url: 'http://node1.test.com:5443') }

      it { is_expected.to compile.and_raise_error(%r{plugin_sync_url must be a plain https://}) }
    end

    context 'with a plugin_sync_url carrying a query' do
      let(:params) { base.merge(plugin_sync_api_cert_sha256: [pin1], plugin_sync_url: 'https://node1.test.com:5443/?x=1') }

      it { is_expected.to compile.and_raise_error(%r{plugin_sync_url must be a plain https://}) }
    end
  end
end
