# frozen_string_literal: true

require 'spec_helper'

# Weekly MITRE ATT&CK catalogue sync switch on the job host (NetRisk S62, T466).
describe 'dockerapp_netrisk' do
  let(:node) { 'node1.test.com' }

  test_on = {
    supported_os: [
      { 'operatingsystem' => 'Debian', 'operatingsystemrelease' => ['10'] },
    ],
  }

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
    enable_backgroundjobs: true,
    plugin_sync_enabled: false,
  }

  on_supported_os(test_on).each do |_os, os_facts1|
    let(:facts) { os_facts1 }

    context 'with attack_catalogue_sync_enabled true' do
      let(:params) { base.merge(attack_catalogue_sync_enabled: true) }

      it { is_expected.to compile }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: include('ExploitationSignals__AttackCatalogueEnabled=true'),
        )
      }
    end

    context 'with attack_catalogue_sync_enabled left at its default' do
      let(:params) { base }

      it { is_expected.to compile }

      it {
        is_expected.to contain_dockerapp__run('nettest_backgroundjobs').with(
          environments: [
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
          ],
        )
      }
    end
  end
end
