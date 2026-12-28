# Packages

Each person and organisation has registries for packages: `https://code.example.org/api/packages/OWNER/…`. What is published there is under **Packages** on their page, with the lines to install it.

For everything that isn't public, and for publishing, sign in with your name and an [access token](tokens.md) with the scope `read:package` or `write:package`. Below, `ada` is the owner and `TOKEN` that token.

A package can be linked to a repository in its settings. It then shows there too, and follows the repository's rights.

## Generic

Any file, under a name and a version:

```sh
curl --user ada:TOKEN --upload-file tools.tar.gz \
  https://code.example.org/api/packages/ada/generic/tools/1.0.0/tools.tar.gz
curl -OJ https://code.example.org/api/packages/ada/generic/tools/1.0.0/tools.tar.gz
```

## Container

```sh
podman login code.example.org                  # your name and TOKEN
podman push localhost/tools code.example.org/ada/tools:1.0
podman pull code.example.org/ada/tools:1.0
```

`docker` takes the same. Helm charts can be kept this way too (`helm push … oci://code.example.org/ada`).

## npm

```sh
npm config set @ada:registry=https://code.example.org/api/packages/ada/npm/
npm config set -- '//code.example.org/api/packages/ada/npm/:_authToken' "TOKEN"
npm publish
npm install @ada/tools
```

## PyPI

```sh
twine upload --repository-url https://code.example.org/api/packages/ada/pypi -u ada -p TOKEN dist/*
pip install --index-url https://code.example.org/api/packages/ada/pypi/simple/ tools
```

## Cargo

In `~/.cargo/config.toml`:

```toml
[registries.forgerbil]
index = "sparse+https://code.example.org/api/packages/ada/cargo/"
```

```sh
cargo login --registry forgerbil "Bearer TOKEN"
cargo publish --registry forgerbil
cargo add tools --registry forgerbil
```

## Go

```sh
curl --user ada:TOKEN --upload-file tools.zip https://code.example.org/api/packages/ada/go/upload
GOPROXY=https://code.example.org/api/packages/ada/go go install example.org/tools@v1.0.0
```

## Maven

The address for `repositories` in `pom.xml` and for `distributionManagement` is `https://code.example.org/api/packages/ada/maven`. In `settings.xml` the token goes into a header, `Authorization: token TOKEN`.

## Composer

```sh
composer config repositories.ada composer https://code.example.org/api/packages/ada/composer
curl --user ada:TOKEN --upload-file tools.zip https://code.example.org/api/packages/ada/composer
```

## Helm

```sh
helm repo add ada https://code.example.org/api/packages/ada/helm
curl --user ada:TOKEN -X POST --upload-file tools-1.0.0.tgz https://code.example.org/api/packages/ada/helm/api/charts
helm install tools ada/tools
```

## NuGet

```sh
dotnet nuget add source --name ada --username ada --password TOKEN https://code.example.org/api/packages/ada/nuget/index.json
dotnet nuget push --source ada --api-key TOKEN Tools.1.0.0.nupkg
```

## RubyGems

```sh
gem install tools --source https://code.example.org/api/packages/ada/rubygems
gem push --host https://code.example.org/api/packages/ada/rubygems tools-1.0.0.gem
```

For pushing, `~/.gem/credentials` has the line `https://code.example.org/api/packages/ada/rubygems: Bearer TOKEN`.

## Debian

```sh
curl --user ada:TOKEN --upload-file tools_1.0_amd64.deb \
  https://code.example.org/api/packages/ada/debian/pool/bookworm/main/upload
```

To install from it:

```sh
sudo curl https://code.example.org/api/packages/ada/debian/repository.key -o /etc/apt/keyrings/ada.asc
echo "deb [signed-by=/etc/apt/keyrings/ada.asc] https://code.example.org/api/packages/ada/debian bookworm main" |
  sudo tee /etc/apt/sources.list.d/ada.list
sudo apt update && sudo apt install tools
```

## RPM

```sh
curl --user ada:TOKEN --upload-file tools-1.0-1.x86_64.rpm https://code.example.org/api/packages/ada/rpm/upload
sudo dnf config-manager addrepo --from-repofile=https://code.example.org/api/packages/ada/rpm.repo
```

## Alpine

```sh
curl --user ada:TOKEN --upload-file tools-1.0-r0.apk https://code.example.org/api/packages/ada/alpine/v3.24/main
```

On the machine that installs, `https://code.example.org/api/packages/ada/alpine/v3.24/main` is a line of `/etc/apk/repositories`, and the key goes into `/etc/apk/keys`: `curl -JO https://code.example.org/api/packages/ada/alpine/key`.

## Arch

```sh
curl --user ada:TOKEN --upload-file tools-1.0-1-x86_64.pkg.tar.zst https://code.example.org/api/packages/ada/arch/extra
```

The package's page shows the lines for `/etc/pacman.conf` and the key.

## Others

ALT, Chef, Conan, Conda, CRAN, pub, Swift and Vagrant are there too. The page of a package shows how to install it, and so does **Packages** as long as it is empty.

## Cleaning up

**Settings → Packages** has rules for this, for yourself or an organisation: keep the newest so many, or those whose version fits a pattern; remove what is older than so many days. A preview shows what would go. It is done every night.
