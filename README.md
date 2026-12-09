# dockerapp_netrisk

This is the dockerapp_netrisk module. Basically what it does is install and configures the netrisk application using docker images. 

## Table of Contents

1. [Description](#description)
1. [Setup - The basics of getting started with dockerapp_netrisk](#setup)
    * [What dockerapp_netrisk affects](#what-dockerapp_netrisk-affects)
    * [Setup requirements](#setup-requirements)
    * [Beginning with dockerapp_netrisk](#beginning-with-dockerapp_netrisk)
1. [Usage - Configuration options and additional functionality](#usage)
1. [Limitations - OS compatibility, etc.](#limitations)
1. [Development - Guide for contributing to the module](#development)

## Description

This is the easiest way to install and configure the netrisk application and also the default recommended one. 

## Setup


### Setup Requirements **OPTIONAL**

This module is dependent of the dockerapp base module.

### Beginning with dockerapp_netrisk

Just call the class and pass the parameters.


## Usage

Just call the class and pass the parameters. See `manifests/init.pp` for the
full list of parameters and their documentation.

### Application data and backups

The api, console and backgroundjobs containers each bind-mount their own
`appdata` directory at `/var/netrisk`, the path where the application keeps its
server state — the JWT signing token and the master key that encrypts stored
integration credentials (webhooks, Jira and Azure DevOps tokens, API keys, OIDC
client secrets, biometric templates). These directories are created mode `0700`
and owned by `$user`.

Because that state survives container recreation, backing up
`${base_app_home}/${service_name}` keeps a host rebuild non-destructive. The
credential master key itself is a separate file with its own backup rule, below.

### The credential master key

The api, console and backgroundjobs containers must hold the **same** master
key, because the job host decrypts what the API encrypted. From 1.7.0 it is one
file on the host, `${conf_configdir}/secrets/master.key` (`0600`, owned by
`uid`, in a `0700` directory), mounted read-only at
`/var/netrisk/NRServer/secrets/master.key` in those three containers and never
in the website. The containers get `FACTER_SECRET_MASTER_KEY_MANAGED=true`, so
images from 2.52.0 read only that file and never create a key. The key is never
an environment variable.

How the file comes to exist:

* **No `secret_master_key` (default).** `Exec[netrisk-master-key-init]` runs
  once (`creates`). It **adopts the key the API already uses**,
  `${conf_homedir_api_appdata}/NRServer/secrets/master.key`, since every stored
  credential is encrypted under it, and generates one (`openssl rand -base64 32`)
  only when there is nothing to adopt. It refuses, and creates nothing, when the
  API's key is malformed or hardware-sealed, or when the API is not enabled on
  this host (set `secret_master_key` to the API host's key there). Its output is
  not logged; to see why it failed, run
  `/srv/scripts/<service_name>/master-key.sh init <api key> <managed key> <uid> true|false`.
* **`secret_master_key` set.** The value is written to the file (Sensitive, no
  diff, no filebucket copy). It must be the base64 encoding of 32 bytes, 43
  characters and `=`. The first write is **refused** when the value differs from
  the API's existing key, because that would orphan every stored credential. Once
  the file exists, Hiera wins: changing the value is a rotation (see NetRisk
  `docs/security/SECRETS.md` §3.7).

Upgrading from 1.6.0: the console and backgroundjobs containers each generated a
key of their own, which the mount now hides. Make sure neither encrypted anything
under it, then move (do not delete) their old
`appdata/NRServer/secrets/master.key`. Confirm the three hosts share one key by
comparing the key id each logs at start-up.

**Back it up, apart from the database backups.** The key file is the one thing
to back up; losing it makes every stored credential unrecoverable, and anyone
holding it with a database dump can decrypt them all. Set
`master_key_backup_dir` to a directory your (encrypted, access-restricted)
secrets backup covers, and the module keeps a copy there as
`<service_name>-master.key` (`0600`, root). A directory under
`${base_app_home}`, which holds the database backups, is refused. Without it,
back up `${conf_configdir}/secrets/master.key` itself, never with the database
dumps under `${conf_homedir_backups}`.

### Plugins and plugin sync

Plugins are delivered to the **API only**; the job host fetches every plugin the
API loaded.

```yaml
dockerapp_netrisk::plugins:
  BastionVaultPlugin:
    source: 'https://repo.example.com/BastionVaultPlugin-1.8.0.zip'  # https://, puppet:/// or an absolute path
    version: '1.8.0'
    sha256: '…'                                                       # of the zip
dockerapp_netrisk::plugin_sync_api_cert_sha256:                      # one value, or two while renewing
  - 'AB:12:…'          # openssl x509 -noout -fingerprint -sha256 -in api.crt
# dockerapp_netrisk::plugin_sync_url: 'https://netrisk-api.internal:5443'  # default: see below
# dockerapp_netrisk::plugin_sync_enabled: false                            # turn sync off on purpose (no pin needed)
# dockerapp_netrisk::attack_catalogue_sync_enabled: true                    # weekly MITRE ATT&CK catalogue sync (job host)
```

* Each package is downloaded with checksum verification, checked again, and
  extracted into `${conf_homedir_api_plugins}/<name>.<version>/` with a
  `.netrisk-puppet-plugin` marker; the API restarts. The zip must hold exactly one
  top-level `*Plugin.dll`; links, paths outside the directory and repeated
  entries are refused. A new version gets a new directory, and superseded
  versions carrying the marker are removed. The directory is never purged, so
  GUI uploads stay, and a plugin removed from Hiera is left in place. A changed
  package needs a new `version`. Needs `unzip` and `sha256sum` on the host.
* The job host gets `FACTER_PLUGIN_SYNC_URL` and
  `FACTER_PLUGIN_SYNC_API_CERT_SHA256` (pins joined by a comma). With the API and
  the job host on this host the default URL is the API container's name,
  `https://<service_name>_api:<api_port>` (`api_server` often resolves to the
  host's own address, which a container cannot reach), and a pin is **required**:
  without one the catalog fails, naming `plugin_sync_api_cert_sha256` and the
  `openssl` command, unless `plugin_sync_enabled: false` turns sync off on
  purpose (then no sync variable is passed). With the API on another host the
  default URL is `https://<api_server>:<api_port>`, the URL alone is passed and
  the trust store validates it. `plugin_sync_url` always overrides the default. Renewing the API certificate: add the new pin, deploy
  the certificate, remove the old pin within 7 days.
* `${conf_homedir_backgroundjobs}/plugins` is mounted at the job host's
  `/netrisk/Plugins` so its synced copies survive a restart; Puppet never
  manages its content.

**Not verified end to end.** The specs cover the catalog this module generates.
The two host scripts (`master-key.sh`, `plugin.sh`) were exercised outside
Puppet; neither the key adoption nor a plugin install has been run by Puppet on
a real host with the containers.

### FerroGate MIA

From image version 2.50.0 the `netrisk-api` and `netrisk-backgroundjobs` images
carry the FerroGate Machine Identity Agent (MIA) client, started by the
entrypoint, so NetRisk can consume data protected by FerroGate. The console and
website images do not have it, and this module never gives them any MIA volume
or variable. Configure it with `mia_mode`:

| `mia_mode` | Effect |
| --- | --- |
| `off` (default) | Nothing changes. Installations that do not set `mia_*` keep the exact same containers. |
| `embedded` | An agent runs inside the container with its own identity. Needs `mia_cmis_endpoint`, `mia_cmis_srv` or a `mia.toml`. |
| `host` | The container uses the MIA of the Docker host through its socket and identifies **as the host**. No agent runs in the container. |
| `auto` | The image chooses at start (host if the socket is mounted, else embedded if there is a CMIS endpoint, else off). The module only mounts the identity, not the host socket, so use `host` explicitly to reach the host MIA. |

Anything but `off` requires `version` >= 2.50.0 (or `latest`) and is rejected at
compile time otherwise, as are: embedded/auto with no endpoint, srv or
`mia.toml`; `host` with an empty `mia_host_socket_dir`; `mia_state_mode:
directory` without `mia_state_dir`; and `mia_config_source` together with
`mia_config_content`. Other `FERROGATE_*` variables go in `mia_env`
(`FERROGATE_ALLOWLIST_FETCH`, ...); keys that have a dedicated parameter are
refused there.

Embedded, identity in a named volume (the default):

```yaml
dockerapp_netrisk::version: '2.50.0'
dockerapp_netrisk::mia_mode: 'embedded'
dockerapp_netrisk::mia_required: true
dockerapp_netrisk::mia_cmis_endpoint: 'https://cmis.example.com:8443'
dockerapp_netrisk::mia_cmis_spki_pin: 'sha256/AbCd...='
dockerapp_netrisk::mia_env:
  FERROGATE_ALLOWLIST_FETCH: 'https://cmis.example.com:8443/allowlist'
# optional: a mia.toml from the node, mounted at /etc/ferrogate/mia.toml:ro
# dockerapp_netrisk::mia_config_source: '/srv/secrets/mia.toml'
```

Host MIA through its socket:

```yaml
dockerapp_netrisk::version: '2.50.0'
dockerapp_netrisk::mia_mode: 'host'
dockerapp_netrisk::mia_required: true
dockerapp_netrisk::mia_host_socket_dir: '/run/ferrogate'   # default
```

**The machine identity must persist.** In embedded mode `/var/lib/ferrogate`
holds the host key and SVID seed. The CMIS pins that key: if it is lost, the
host is rejected until a CMIS operator clears the binding. The image
deliberately has no `VOLUME` there and its entrypoint refuses to start the
embedded agent without an explicit mount, so the module always mounts it: a
named volume `<mia_state_volume>-api` / `-backgroundjobs` (default base
`<service_name>-mia`), or, with `mia_state_mode: directory`, the host
directories `<mia_state_dir>/api` and `/backgroundjobs` (mode `0700`; the
entrypoint chowns them to the agent account, so the owner is not managed). Each
container has its own identity. Include these in your backups and do not
`docker volume rm` them.

**In host mode the host allowlist must admit the application by the binary's
hash.** Entries restricted by path never match, because the container is
outside the mount namespace of the host MIA. The module mounts the
*directory* `mia_host_socket_dir` at `/run/ferrogate-host:ro`, not the socket
file, because the host MIA recreates the socket when it restarts.

Environment variables (including `mia_env`) are visible in `docker inspect`,
exactly like `FACTER_DBPASSWORD`. The SPKI pin is not a secret, but keep real
FerroGate credentials out of them; supply them in `mia.toml` instead, whose
`mia_config_source` file can be `0600` on the node. The `mia.toml` is mounted
as a single file, so after Puppet rewrites it the containers must be restarted
to see the new content.

**Not verified end to end.** The image build, attestation against a real CMIS
and the host socket path were not tested against the images. The specs cover
the catalog this module generates, not the behaviour of the agent.

## Limitations

See `metadata.json` for the supported operating systems.

## Development

This module is developed and tested with
[Regent](https://github.com/felipe-quintella/regent), a self-contained,
Rust-based PDK alternative with an embedded Ruby runner. PDK and a host Ruby /
Bundler toolchain are **not** required.

```sh
regent bootstrap   # one-time: install the gems Regent needs
regent fixtures    # install the modules declared in .fixtures.yml
regent validate    # parse manifests + metadata.json, lint
regent test        # run the rspec-puppet specs
regent build       # produce a Forge-ready tarball in pkg/
```

See [AGENTS.md](AGENTS.md) for the full contributor / agent workflow.

