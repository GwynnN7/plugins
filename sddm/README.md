# novae login screen

An SDDM theme in the shell's colours, with Wi-Fi, battery and a power menu. The shell keeps it in step with
your scheme and wallpaper, so it needs [the shell](https://github.com/novae-dots/shell) installed to look right.

## Installing

The easiest way is the *SDDM login screen* plugin in *Nexus → Plugins*, which also keeps it up to date. The
[dotfiles](https://github.com/novae-dots/dotfiles) installer can set it up too, with
`./install.sh --with login-screen`.

By hand, from the top of this repository:

```sh
sudo ./sddm/install-theme.sh --current
```

| Option | |
|---|---|
| `--current` | Makes it the theme SDDM shows |
| `--fingerprint`, `--no-fingerprint` | Allows fingerprint logins, or stops allowing them |
| `--no-network` | Leaves out the Wi-Fi chip |

## Previewing

`./sddm/preview.sh` opens the theme in a window, without SDDM and without installing anything. Any password
logs in, apart from `wrong`. Add `--fullscreen` or `--size 2560x1440` to see it at another size.
