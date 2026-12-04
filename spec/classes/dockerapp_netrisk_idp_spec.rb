# frozen_string_literal: true

require 'spec_helper'

describe 'dockerapp_netrisk' do
  let(:node) { 'node1.test.com' }

  test_on = {
    supported_os: [
      { 'operatingsystem' => 'Debian', 'operatingsystemrelease' => ['10'] },
    ],
  }

  idp_pem = <<~PEM
        -----BEGIN CERTIFICATE-----
        MIIDdjCCAl6gAwIBAgIQTG86NlLBwtrJxDkDzp7VFzANBgkqhkiG9w0BAQsFADB3
        MSgwJgYDVQQDDB9NYW5hZ2VFbmdpbmUgQURTZWxmU2VydmljZSBQbHVzMQwwCgYD
        VQQLDANTU08xETAPBgNVBAoMCFpvaG9Db3JwMRAwDgYDVQQHDAdDaGVubmFpMQsw
        CQYDVQQIDAJUTjELMAkGA1UEBhMCSU4wHhcNMjUxMTE4MTMzMTI3WhcNMjcxMTE4
        MTM0MTI3WjB3MSgwJgYDVQQDDB9NYW5hZ2VFbmdpbmUgQURTZWxmU2VydmljZSBQ
        bHVzMQwwCgYDVQQLDANTU08xETAPBgNVBAoMCFpvaG9Db3JwMRAwDgYDVQQHDAdD
        aGVubmFpMQswCQYDVQQIDAJUTjELMAkGA1UEBhMCSU4wggEiMA0GCSqGSIb3DQEB
        AQUAA4IBDwAwggEKAoIBAQCGhqzQEm3GdvwKtzSBi+9Znu1r3zSH6QsgdOSjZgMY
        Hq9O5baSRtV70wXUn41UAzIuA4B7+8lT714xFirUzUOT+LXq7prg7UM/Il4vec1F
        PijWQYv9xoc4Zu1urJaXyGD25W8VMhigx6x3nwgzUMlhwMH99Sm/0PfW6E2KQmCT
        PaFBTw0Ftq3NtMj2Lb2yHFc61qVSE9AvBDC4mUpunrtYYx+qSmt2iEkuseQ+iqgy
        MVWtreW8y7ntlvfMVaxRoaTjQLFc0J+877xH4Rp344lGL9tsCLD+pHUj6Dd7u+TD
        xrViLN6+YQhUapH2ygV6Y2/wBrku/4yVKKbf86AIoVJ7AgMBAAEwDQYJKoZIhvcN
        AQELBQADggEBAGTtfJvzlQKChdzNpllQReeDrF1AqkTPGK6IKNCuNH8QTVss8uTS
        fgDAD0CvpynMaZuxLFpGIq0lm/q87GPRnPLco0tjfg+KRy72at7bet6Cl7yS9ZyI
        3DBuVIQg+eNniuSXUDUlznC5iKyUq/P+eQYglzQzCKVJvTsTmzntdYlyaeeMCMbp
        vP5z1kDbVNcNdXlg8SnVX7a6XS9Y1aNgHewMHEqZMDm5iB8l5XlJS4x72F8Y3r4a
        Rcgkg4Z8GcWf4kgT8vTcZ0qitHv1pGkGHqpY1XTpoGDCPVTO+PMOXTxUaI4g7Wj+
        qsH/d9qJ/ejz6VsHfkpQidhWKYzyy1eNteE=
        -----END CERTIFICATE-----
  PEM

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

    context 'with idp_certificate_content' do
      let(:params) { base.merge(idp_certificate_content: idp_pem) }

      it { is_expected.to compile }
      it {
        is_expected.to contain_file('/srv/application-config/nettest/api/certs/idp.pem').with(
          ensure: 'file',
          content: idp_pem,
        )
      }
      it {
        is_expected.to contain_dockerapp__run('nettest_api').with(
          subscribe: [
            'File[/srv/application-config/nettest/api/certs/idp.pem]',
            'File[/srv/application-config/nettest/secrets/master.key]',
          ],
        )
      }
    end

    context 'with a private key in idp_certificate_content' do
      let(:params) { base.merge(idp_certificate_content: "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n") }

      it { is_expected.to compile.and_raise_error(%r{private key was supplied}) }
    end
  end
end
