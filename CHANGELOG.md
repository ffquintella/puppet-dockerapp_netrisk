# Changelog

All notable changes to this project will be documented in this file.

## Release 1.9.1

**Bugfixes**
- `netrisk-console`: add a `/usr/bin/netrisk-console` symlink so
  `sudo netrisk-console` resolves (`/usr/local/bin` is not in sudo's
  `secure_path` on RHEL).
- `netrisk-console` template: remove the blank line before the shebang.

## Release 1.9.0

**Features**
- `attack_catalogue_sync_enabled` (Boolean, default `false`): passes
  `ExploitationSignals__AttackCatalogueEnabled=true` to the backgroundjobs
  container, turning on the weekly MITRE ATT&CK catalogue sync. Default leaves
  the application's own default (off).

## Release 1.8.0

**Breaking change: plugin sync without a pin now fails the catalog**
With the API and the job host (`enable_api` and `enable_backgroundjobs`) on the
same host and no `plugin_sync_api_cert_sha256`, the module only logged a
`warning()` and left plugin sync off, so scheduled syncs failed at runtime
("secret-vault plugin ... is not installed on the job host") without anyone
noticing. The catalog now fails with a message naming the parameter and the
command (`openssl x509 -noout -fingerprint -sha256 -in <api certificate>`).
Nodes that compile today without a pin will stop compiling: set the pin, or set
the new `plugin_sync_enabled => false` to turn sync off on purpose (no sync
variable reaches the job host, no pin required).

**Features**
- `plugin_sync_enabled` (Boolean, default `true`).

**Fixes**
- Default sync URL on a host running both the API and the job host is now
  `https://<service_name>_api:<api_port>` (the API container's name on the Docker
  network) instead of `https://<api_server>:<api_port>`, which a container cannot
  reach when `api_server` resolves to the host's own address. `plugin_sync_url`
  still overrides it. With the API on another host the default is unchanged.

## Release 1.7.0

**Breaking change: the credential master key is one managed file**
The api, console and backgroundjobs containers now share one key file,
`${conf_configdir}/secrets/master.key` (`0600`, owned by `uid`, directory
`0700`), mounted read-only at `/var/netrisk/NRServer/secrets/master.key`; the
website never gets it. `FACTER_SECRET_MASTER_KEY` is no longer passed (it never
reached the application); `FACTER_SECRET_MASTER_KEY_MANAGED=true` is passed
instead, which NetRisk images from 2.52.0 render as
`Secrets:MasterKeyManagedExternally`. Without `secret_master_key` the file is
created once by `Exec[netrisk-master-key-init]`, which **adopts the API's
existing key** (`<api appdata>/NRServer/secrets/master.key`) and generates one
only on a new installation; it refuses to generate when that key is malformed or
hardware-sealed, or when the API is not enabled on the host. With
`secret_master_key` the value is written to the file, but the first write is
refused when it differs from the key the API already uses, since that would
orphan every stored credential. `secret_master_key` now requires its `=`
padding. The containers restart when the key file changes.

Before upgrading: the console and backgroundjobs containers each had their own
key, which the mount now hides. Check that neither encrypted anything under it,
and afterwards move (do not delete) their old `appdata/NRServer/secrets/master.key`.

**Features**
- `master_key_backup_dir`: keeps a copy of the key file (`0600`, root) in a
  directory your secrets backup covers; refused under the application data tree
  that holds the database backups.
- `plugins`: `{ name => { source, version, sha256 } }` packages are downloaded
  with checksum verification and extracted into
  `${conf_homedir_api_plugins}/<name>.<version>/` with a marker file; superseded
  versions carrying the marker are removed, the directory is never purged, and
  the API restarts. Needs `unzip` and `sha256sum` on the host.
- `plugin_sync_api_cert_sha256` (one or two pins) and `plugin_sync_url`
  (default `https://<api_server>:<api_port>`) are passed to the backgroundjobs
  container as `FACTER_PLUGIN_SYNC_API_CERT_SHA256` and
  `FACTER_PLUGIN_SYNC_URL`. While the API and the job host both run on the host,
  sync stays off (with a warning) until a pin is set.
- The backgroundjobs container mounts `${conf_homedir_backgroundjobs}/plugins` at
  `/netrisk/Plugins`, so synced plugins survive a restart; Puppet never manages
  its content.

## Release 1.6.0

**Features**
New parameter `idp_certificate_content`: PEM of the SAML IdP signing
certificate, written to `certs/idp.pem` instead of using the `idp_certificate`
file source. A value containing `PRIVATE KEY` fails at compile time. The API
container now subscribes to `idp.pem`, so a certificate change restarts it (the
file is bind-mounted and only read at start). Without the new parameter the
catalog is unchanged apart from that subscription.

## Release 1.5.0

**Features**
FerroGate MIA (Machine Identity Agent) support for the `api` and
`backgroundjobs` containers, which carry the client from image version 2.50.0
(console and website never get it). New parameters: `mia_mode` (`off` default,
`auto`, `embedded`, `host`), `mia_required`, `mia_cmis_endpoint`,
`mia_cmis_srv`, `mia_cmis_spki_pin`, `mia_allowlist_key`, `mia_env`,
`mia_config_source` / `mia_config_content`, `mia_state_mode`,
`mia_state_volume`, `mia_state_dir` and `mia_host_socket_dir`. Embedded and auto
always mount the machine identity at `/var/lib/ferrogate` (named volume or host
directory); host mode mounts the socket directory at `/run/ferrogate-host:ro`.
Invalid combinations and `version` < 2.50.0 fail at compile time. With the
default `mia_mode: off` the catalog is unchanged. See the README.

## Release 1.4.0

**Breaking change**
`db_password`, `api_ssl_cert_pwd`, `website_ssl_cert_pwd`, `sp_certificate_pwd`
and `secret_master_key` are now `Sensitive` (`Sensitive[String]`, and
`Optional[Sensitive[String[1]]]` for `secret_master_key`), so they are redacted
in logs and reports. Plain strings are no longer accepted: wrap the values in
Hiera with `lookup_options` / `convert_to: Sensitive`, or pass `Sensitive(...)`.

## Release 1.3.0

**Features**
New optional `api_ssl_cert_base64`, `website_ssl_cert_base64` and
`sp_certificate_base64` parameters. When set, the PFX is decoded from the
base64 value (e.g. straight from Hiera) and written to the certs directory, so
the certificate no longer has to be staged on the node beforehand. The
`*_cert_file` parameters are still used when no base64 value is given.

## Release 1.2.0

**Bugfixes**
Persist the application data directory. `/var/netrisk` was not a volume, so every
time a container was recreated — an image bump, a `docker rm`, a host rebuild —
the credential encryption key was discarded and every stored integration
credential (Slack/Teams webhooks, Jira and Azure DevOps tokens, Trend Micro and
SecurityScorecard API keys, OIDC client secrets, FaceID templates) had to be
re-entered. The api, console and backgroundjobs containers now bind-mount a
per-service `appdata` directory (mode `0700`) at `/var/netrisk`.

**Features**
New optional `secret_master_key` parameter. When set it is passed to the api,
console and backgroundjobs containers as `FACTER_SECRET_MASTER_KEY`, so the key
can come from Hiera (eyaml) or a vault instead of being host state. It must be
the base64 encoding of 32 bytes (`openssl rand -base64 32`) and is rejected at
compile time otherwise.


## Release 1.1.3

**Changed**
Migrate module tooling from PDK to Regent (removed pdk.yaml/.sync.yml/Gemfile/binstubs, added AGENTS.md, regent-based Rakefile and dev docs).


## Release 0.6.1

**Features**
Including backups


## Release 0.5.2-3

**Bugfixes**
Fix sp_certificate

## Release 0.5.1

**Features**
Including SAML support

## Release 0.4.10-11

**Bugfixes**
Fix netrisk-console parameter passing

## Release 0.4.7-9

**Bugfixes**
netrisk-console template

## Release 0.4.6

**Features**
Including shortcut to consoleclient command

## Release 0.4.5

**Bugfixes**
Fix directory ownership

## Release 0.4.4

**Bugfixes**
Website starting parameters

## Release 0.4.3

**Bugfixes**
Website starting parameters


## Release 0.4.2

**Bugfixes**
Console starting 


## Release 0.4.1

**Features**
Including background jobs installation


## Release 0.3.2

**Bugfixes**
Log mapping

## Release 0.3.1

**Features**
Log mapping


## Release 0.2.1

**Features**
Better code format
User ID parameters

## Release 0.1.8

**Bugfixes**

## Release 0.1.9

**Features**
User determination

## Release 0.1.8

**Bugfixes**
Small fix on mount points


## Release 0.1.5

**Features**

**Bugfixes**
Lint & tests

**Known Issues**

## Release 0.1.5

**Features**

**Bugfixes**
Docker network

**Known Issues**


## Release 0.1.0

**Features**

**Bugfixes**

**Known Issues**
