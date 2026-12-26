# UTM-GTA Online Patch

A macOS host patch for **UTM 5.0.9** that fixes the crash when entering GTA Online in *Grand Theft Auto V Enhanced* inside a Windows 11 ARM64 virtual machine on Apple Silicon.

It creates a separate app called **UTM-GTA.app** from your installed copy of UTM. Your original UTM app, virtual machines, game files, and Windows drivers are not modified.

## Requirements

- macOS on Apple Silicon
- Official **UTM 5.0.9** installed in `/Applications/UTM.app`
- A working Windows 11 ARM64 virtual machine with UTM's official graphics driver

## Installation

1. Download `UTM-GTA-Patch-v5.0.9.zip` from [Releases](https://github.com/alikia2x/utm-gta-online-patch/releases), quit UTM completely, and unzip the archive.
2. Open the unzipped folder and double-click `Install UTM-GTA.command`. Depending on your macOS settings, you may need to approve permissions or adjust privacy settings (if macOS blocks the file, right-click it and select **Open**, or run `bash install.sh` inside that folder in Terminal).
3. Wait about 15 to 20 seconds until it finishes, then open `UTM-GTA.app` from your Applications folder. Your existing virtual machines will appear automatically. Before starting Windows, right-click your virtual machine, go to **Edit → Network**, make sure **Network Mode** is set to **Emulated VLAN**, and save.
4. Boot the virtual machine and launch *GTA V Enhanced* as usual. If everything goes well, GTA Online should load normally.

macOS reserves **Shared Network** for apps signed by UTM's official developer certificate, which is why the patched copy must use **Emulated VLAN**.

## Uninstallation

Run `Uninstall UTM-GTA.command`, or drag `UTM-GTA.app` from your Applications folder to the Trash. Your original UTM app and virtual machines remain untouched.

## Source

The patch lives in [`patches/virglrenderer-reject-non-cross-adapter-row-major.patch`](patches/virglrenderer-reject-non-cross-adapter-row-major.patch) and applies to `utmapp/virglrenderer` at commit `dd0652b13e589c4c124ea79123a3adcd85173f4f`. It enforces the DirectX 12 rule for `ROW_MAJOR` textures on the macOS host side so the unmodified Windows driver falls back cleanly instead of advertising unsupported memory capabilities.

The compiled `QEMURenderServer` binary is distributed inside the release archive rather than tracked in this repository. Its SHA-256 checksum is stored in [`payload/QEMURenderServer.sha256`](payload/QEMURenderServer.sha256).

To rebuild `payload/QEMURenderServer` yourself (requires Xcode or Command Line Tools, `meson`, `ninja`, `pkg-config`, `git`, and UTM 5.0.9 installed in `/Applications/UTM.app`):

```zsh
bash scripts/build-render-server.sh
```

## License

MIT. See [LICENSE](LICENSE).
