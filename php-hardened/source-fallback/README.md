# Source files kept as a last resort

A file here is used by `alpine-fetch.sh` only when the upstream hosts have failed for its package, and only if it has the
sha512 that the package's APKBUILD names (`alpine-verify.sh` refuses it otherwise). The folder name is the package's origin.

- `apk-tools/apk-tools-v3.0.15.tar.gz`: the source of apk-tools 3.0.15, from
  https://gitlab.alpinelinux.org/alpine/apk-tools/-/archive/v3.0.15/apk-tools-v3.0.15.tar.gz. gitlab.alpinelinux.org refuses
  the GitHub runners (HTTP 418) and Alpine's distfiles mirror does not hold it. apk-tools is licensed GPL-2.0, which permits
  keeping its source.

When Alpine moves a package to a newer version, replace its file here with the file of the new version.
