# micro-agecrypt

[English](README.md) | [简体中文](README-zhcn.md)

一个用于在 [micro](https://micro-editor.github.io/) 中使用 [age](https://age-encryption.org/) 加解密选中文本的插件。

`micro-agecrypt` 是 micro 插件 `agecrypt` 的仓库。它使用受密码保护的 `age` 身份文件处理 micro 中选中的文本：加密时可以直接复制密文或替换选区，解密时可以在只读分屏中纯内存查看明文。

## 功能

- 使用本机公钥加密，也支持 `recipients.txt` 中的别名和多个收件人。
- 密文为 ASCII armor，可直接粘贴到聊天、邮件或编辑器中。
- `Alt-r` / `Alt-R` 分别把密文复制到剪贴板或直接替换选区。
- `Alt-v` 解密选区，在 micro 内新开只读分屏显示明文。
- 密码提示在 micro 的临时终端标签中完成，密码不回显，按 `Ctrl-C` 可取消。
- 密码错误、密文损坏、私钥不匹配等情况会显示清晰的英文错误提示。

## 依赖

- micro `>= 2.0.15`（已在 2.0.15 上测试）
- age `>= 1.4.0`（已在 1.4.0 上测试，包含 `age-keygen`）
- 剪贴板工具（复制密文、复制公钥时需要）：
  - Wayland：`wl-clipboard`（`wl-copy`）
  - X11：`xclip` 或 `xsel`
  - macOS：`pbcopy`
- 只读内存解密视图依赖 micro 内置终端模拟器（Linux、macOS、BSD 支持）。

## 安装

### 手动安装

```bash
git clone https://github.com/0x7fa0/micro-agecrypt.git ~/.config/micro/plug/agecrypt
```

重启 micro，或在 micro 内按 `Ctrl-e` 执行 `reload`。

### 通过 micro 插件渠道

仓库中的 `repo.json` 已按 micro 插件格式准备好。推送仓库后，创建并推送 `v1.0.0` tag 和 release，然后可以向 [micro-editor/plugin-channel](https://github.com/micro-editor/plugin-channel) 提交 PR，添加指向本仓库 raw `repo.json` 的链接。

## 密钥配置

插件不会自动生成密钥，也不会读取明文私钥。第一次使用时，生成一个由密码加密的 `age` 身份文件：

```bash
mkdir -p ~/.config/age
chmod 700 ~/.config/age

age-keygen -o ~/.config/age/keys.txt
age-keygen -y ~/.config/age/keys.txt > ~/.config/age/public.txt
age -p -a -o ~/.config/age/keys.txt.age ~/.config/age/keys.txt

shred -u ~/.config/age/keys.txt
chmod 600 ~/.config/age/keys.txt.age
```

`age -p` 会提示设置加密私钥的密码。只需要保管 `keys.txt.age` 和密码，不要把二者发给别人；可以分享 `public.txt` 让其他人给你加密消息。

### 收件人别名

创建 `~/.config/age/recipients.txt`，每行一个收件人：

```text
alice age1...
bob ssh-ed25519 AAAA... bob@example.com
```

然后在命令栏使用：

```text
age-encrypt alice
age-encrypt me alice bob
```

## 用法

### 快捷键

| 按键 | 操作 |
| --- | --- |
| `Alt-r` | 用本机公钥加密选区，密文复制到剪贴板 |
| `Alt-R` | 用本机公钥加密选区，并直接替换选区 |
| `Alt-v` | 解密选区，在 micro 内新开只读分屏显示明文 |
| `Alt-o` | 打开 `age-encrypt` 命令，输入其他收件人后加密 |

### 命令

```text
age-encrypt [me|self|别名|age1...]...
age-encrypt-replace [me|self|别名|age1...]...
age-decrypt-view
age-pubkey
```

- `age-encrypt`：没有参数时使用本机公钥加密并复制密文到剪贴板。
- `age-encrypt-replace`：加密选区并替换为密文。
- `age-decrypt-view`：解密选区，在只读分屏显示明文。
- `age-pubkey`：复制本机公钥到剪贴板。

### 示例

- 加密给自己：选中文本后按 `Alt-r`，再把密文粘贴到目标位置。
- 加密给其他人：选中文本后按 `Ctrl-e`，输入 `age-encrypt alice` 回车，密文会复制到剪贴板；若要直接替换选区，使用 `age-encrypt-replace alice`。
- 只读查看密文：选中密文后按 `Alt-v`，在临时终端标签中输入私钥密码，解密完成后会在当前窗口打开 `[age plaintext]` 只读分屏。按 `Ctrl-q` 可关闭该分屏。
- 发送自己的公钥：`Ctrl-e` 执行 `age-pubkey`。

## 安全说明

### 明文与临时文件

核心口径：明文只存在内存中，需要写入临时文件的只有密文和运行状态。

- 加密时，选中的明文直接从 micro 缓冲区通过 stdin 管道发送给 `age`，不写入临时文件；`age` 生成的密文写入权限为 `700` 的临时目录中的 `ciphertext.age`，复制到剪贴板或替换选区后立即删除临时目录。
- 解密时，插件只截取从 `-----BEGIN AGE ENCRYPTED FILE-----` 到 `-----END AGE ENCRYPTED FILE-----`（含标记）的内容，写入权限为 `700` 的临时目录中的 `ciphertext.age`；选区中夹带的其它明文不会进入临时文件。`age` 不指定 `-o`，明文只通过 stdout 管道进入内存。
- 临时目录中只包含密文和运行状态/错误文件，回调结束后立即删除。
- 插件不使用 tmpfs，不提供明文剪贴板命令，不自动将明文写入剪贴板，也不会把明文替换到原选区。

### 只读解密流程

1. 插件将选中的密文写入 `mktemp -d` 创建、权限为 `700` 的临时目录；该目录不写明文。
2. 插件打开 micro 内置终端模拟器标签，在其中运行：

   ```text
   age --decrypt -i ~/.config/age/keys.txt.age <ciphertext>
   ```

3. `age` 在临时终端标签中提示输入密码；密码不回显，按 `Ctrl-C` 可取消。
4. 不向 `age` 传 `-o`，因此明文只写到 stdout，由 micro 在内存中捕获；stderr 和退出码分别写入临时错误日志和状态文件。
5. `age` 退出后，临时终端标签关闭，插件立即删除临时目录。
6. 退出码为 `0` 时，插件创建无文件路径、只读的 `[age plaintext]` 缓冲区，并在当前窗口横向分屏显示；原选区和原缓冲区保持不变。

`age-decrypt-view` 是插件唯一的解密输出方式，只读解密视图的明文全程只经过 stdout 管道进入内存。

### age 密钥类型

`age` 1.4 默认生成抗量子混合密钥（公钥通常以 `age1pq1` 开头）。同一条密文不能混用抗量子公钥和传统 `age1` 公钥；多人加密时请确保所有收件人公钥类型一致。

## 配置

默认路径：

- 加密后的私钥：`~/.config/age/keys.txt.age`（建议权限 `600`）
- 本机公钥：`~/.config/age/public.txt`
- 收件人别名：`~/.config/age/recipients.txt`

可用环境变量覆盖：

- `AGE_CRYPT_IDENTITY`
- `AGE_CRYPT_PUBLIC_KEY`
- `AGE_CRYPT_RECIPIENTS`

## 仓库结构

```text
.
├── agecrypt.lua
├── help/agecrypt.md
├── repo.json
├── README.md
├── README-zhcn.md
└── .gitignore
```

插件版本号定义在 `agecrypt.lua` 第一行的 `VERSION`，需要和 `repo.json`、Git tag 保持同步。

## 发布清单

1. 如果仓库迁移或改名，同步更新 `repo.json` 和两份 README 中的仓库地址。
2. 创建 GitHub 仓库并推送；如果需要 micro 插件管理器按 tag 下载，创建并推送 `v1.0.0` tag。
3. 确认没有提交私钥、密码、明文测试文件或本地路径。
4. 按需添加开源许可证文件。
