# micro-agecrypt

[English](README.md) | [简体中文](README-zhcn.md)

A [micro](https://micro-editor.github.io/) plugin for encrypting and decrypting selected text with [age](https://age-encryption.org/).

`micro-agecrypt` is the repository for the micro plugin `agecrypt`. It uses a passphrase-protected `age` identity to handle selected text in micro: encryption can copy ciphertext or replace the selection directly, while decryption opens plaintext in a read-only, in-memory split.

## Features

- Encrypt to your local public key, or use aliases from `recipients.txt` and multiple recipients.
- ASCII-armored ciphertext that can be pasted into chat, email, or an editor.
- `Alt-r` / `Alt-R` copy the ciphertext to the clipboard or replace the selection directly.
- `Alt-v` decrypts the selection and opens plaintext in a new read-only split inside micro.
- Passphrase prompts run in a temporary terminal tab inside micro; input is hidden and `Ctrl-C` cancels.
- Clear English error messages for wrong passphrases, corrupted ciphertext, unmatched keys, and other failures.

## Requirements

- micro `>= 2.0.15` (tested on 2.0.15)
- age `>= 1.4.0` (tested on 1.4.0, including `age-keygen`)
- A clipboard tool (needed for copying ciphertext and copying the public key):
  - Wayland: `wl-clipboard` (`wl-copy`)
  - X11: `xclip` or `xsel`
  - macOS: `pbcopy`
- The read-only in-memory decryption view requires micro's built-in terminal emulator (supported on Linux, macOS, and BSD).

## Installation

### Manual installation

```bash
git clone https://github.com/0x7fa0/micro-agecrypt.git ~/.config/micro/plug/agecrypt
```

Restart micro, or run `reload` from micro's command bar (`Ctrl-e`).

### Through the micro plugin channel

The repository includes a `repo.json` in micro plugin format. After pushing the repository, create and push the `v1.0.0` tag and release, then submit a PR to [micro-editor/plugin-channel](https://github.com/micro-editor/plugin-channel) adding a link to the raw `repo.json` in this repository.

## Key Setup

The plugin never generates keys or reads a plaintext private key. On first use, create a passphrase-encrypted `age` identity file:

```bash
mkdir -p ~/.config/age
chmod 700 ~/.config/age

age-keygen -o ~/.config/age/keys.txt
age-keygen -y ~/.config/age/keys.txt > ~/.config/age/public.txt
age -p -a -o ~/.config/age/keys.txt.age ~/.config/age/keys.txt

shred -u ~/.config/age/keys.txt
chmod 600 ~/.config/age/keys.txt.age
```

`age -p` prompts you to set a passphrase for the encrypted identity. Keep `keys.txt.age` and its passphrase private; never share either. You can share `public.txt` so others can encrypt messages to you.

### Recipient aliases

Create `~/.config/age/recipients.txt` with one recipient per line:

```text
alice age1...
bob ssh-ed25519 AAAA... bob@example.com
```

Then use them from the command bar:

```text
age-encrypt alice
age-encrypt me alice bob
```

## Usage

### Shortcuts

| Key | Action |
| --- | --- |
| `Alt-r` | Encrypt the selection with the local public key and copy ciphertext to the clipboard |
| `Alt-R` | Encrypt the selection with the local public key and replace the selection |
| `Alt-v` | Decrypt the selection and open plaintext in a new read-only split inside micro |
| `Alt-o` | Open the `age-encrypt` command to enter other recipients and encrypt |

### Commands

```text
age-encrypt [me|self|alias|age1...]...
age-encrypt-replace [me|self|alias|age1...]...
age-decrypt-view
age-pubkey
```

- `age-encrypt`: with no arguments, encrypt with the local public key and copy ciphertext to the clipboard.
- `age-encrypt-replace`: encrypt the selection and replace it with ciphertext.
- `age-decrypt-view`: decrypt the selection and show plaintext in a read-only split.
- `age-pubkey`: copy the local public key to the clipboard.

### Examples

- Encrypt for yourself: select text and press `Alt-r`, then paste the ciphertext wherever needed.
- Encrypt for others: select text, press `Ctrl-e`, enter `age-encrypt alice`, and press Enter. The ciphertext is copied to the clipboard; use `age-encrypt-replace alice` to replace the selection instead.
- View ciphertext read-only: select the ciphertext and press `Alt-v`, then enter the identity passphrase in the temporary terminal tab. A read-only `[age plaintext]` split opens in the current window when decryption completes. Press `Ctrl-q` to close it.
- Share your public key: press `Ctrl-e` and run `age-pubkey`.

## Security Notes

### Plaintext and temporary files

Key rule: plaintext exists only in memory; only ciphertext and runtime state are written to temporary files.

- During encryption, selected plaintext is sent directly from the micro buffer to `age` over stdin and is never written to a temporary file. `age` writes ciphertext to `ciphertext.age` in a temporary directory with `700` permissions, which is deleted immediately after the ciphertext is copied or used to replace the selection.
- During decryption, the plugin extracts only the content from `-----BEGIN AGE ENCRYPTED FILE-----` through `-----END AGE ENCRYPTED FILE-----` (inclusive) and writes it to `ciphertext.age` in a temporary directory with `700` permissions. Any other plaintext in the selection never enters the temporary file. `age` is run without `-o`, so plaintext returns only through stdout into memory.
- The temporary directory contains only ciphertext and runtime status/error files; it is deleted as soon as the callback finishes.
- The plugin does not use tmpfs, provides no plaintext clipboard command, never writes plaintext to the clipboard automatically, and never replaces the original selection with plaintext.

### Read-only decryption flow

1. The plugin writes the selected ciphertext to a temporary directory with `700` permissions created by `mktemp -d`; this directory contains no plaintext.
2. The plugin opens micro's built-in terminal emulator tab and runs:

   ```text
   age --decrypt -i ~/.config/age/keys.txt.age <ciphertext>
   ```

3. `age` prompts for the passphrase in the temporary terminal tab; input is hidden and `Ctrl-C` cancels.
4. No `-o` flag is passed to `age`, so plaintext is written only to stdout and captured in memory by micro; stderr and the exit status are written to a temporary error log and status file.
5. After `age` exits, the temporary terminal tab closes and the plugin immediately deletes the temporary directory.
6. When the exit status is `0`, the plugin creates a file-path-less, read-only `[age plaintext]` buffer and opens a horizontal split in the current window; the original selection and buffer remain unchanged.

`age-decrypt-view` is the only decryption output path in the plugin. Plaintext in the read-only decryption view always travels only through the stdout pipe into memory.

### age key types

`age` 1.4 generates post-quantum hybrid keys by default (public keys typically start with `age1pq1`). A single ciphertext cannot mix post-quantum and classic `age1` recipients; when encrypting to multiple recipients, make sure all public keys are of the same type.

## Configuration

Default paths:

- Passphrase-encrypted identity: `~/.config/age/keys.txt.age` (recommended permissions `600`)
- Local public key: `~/.config/age/public.txt`
- Recipient aliases: `~/.config/age/recipients.txt`

Override with environment variables:

- `AGE_CRYPT_IDENTITY`
- `AGE_CRYPT_PUBLIC_KEY`
- `AGE_CRYPT_RECIPIENTS`

## Repository Layout

```text
.
├── agecrypt.lua
├── help/agecrypt.md
├── repo.json
├── README.md
├── README-zhcn.md
└── .gitignore
```

The plugin version is defined by `VERSION` on line 1 of `agecrypt.lua` and must stay in sync with `repo.json` and the Git tag.

## Publishing Checklist

1. Update the repository URLs in `repo.json` and both READMEs if the repository is moved or renamed.
2. Create and push the GitHub repository; create and push the `v1.0.0` tag if you want micro's plugin manager to download by tag.
3. Make sure no private keys, passphrases, plaintext test files, or local paths are committed.
4. Add an open-source license file if desired.
