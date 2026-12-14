# apt signing key

`opencode-termux.gpg` is the **public** half of the key that signs the Termux APT
index (`Packages`, `Release`, `InRelease`, `Release.gpg`). `setup-apt.sh`
installs it to `$PREFIX/etc/apt/keyrings/opencode.gpg` and the APT source line
references it with `signed-by=`.

Export it with the full fingerprint of the key:

```sh
gpg --export <FULL_FINGERPRINT> > apt/opencode-termux.gpg
```

The file must be a **binary** keyring: apt's `gpgv` cannot read an
ASCII-armored key from `signed-by=`. If you only have the armored form,
convert it: `gpg --dearmor < key.asc > apt/opencode-termux.gpg`.

The private half lives only in the `APT_GPG_PRIVATE_KEY` Actions secret (plus
`APT_GPG_PASSPHRASE` if the key is protected). Never commit it.
