# agecrypt

使用 `age` 对 micro 中选中的文本进行加解密。私钥使用密码保护，只在解密时通过终端提示输入密码。

## 快捷键

| 按键 | 操作 |
| --- | --- |
| `Alt-r` | 用本机公钥加密选区，密文复制到剪贴板 |
| `Alt-R` | 用本机公钥加密选区，并直接替换选区 |
| `Alt-v` | 解密选区，在 micro 内新开只读分屏显示明文（纯内存） |
| `Alt-o` | 打开 `age-encrypt` 命令，输入其他收件人别名后加密 |

## 命令

```text
age-encrypt [me|self|别名|age1...]...
age-encrypt-replace [me|self|别名|age1...]...
age-decrypt-view
age-pubkey
```

- `age-encrypt`：没有参数时使用本机公钥加密并复制到剪贴板。
- `age-encrypt alice`：只用 `alice` 的公钥加密。
- `age-encrypt me alice bob`：同时加密给你自己和多个收件人。
- `age-decrypt-view`：解密选区，在 micro 内新开只读分屏显示明文；不复制到剪贴板，不替换原选区。
- `age-pubkey`：复制本机公钥到剪贴板，方便发给别人。

加密输出为 ASCII armor 文本，可以直接粘贴到聊天、邮件或其他编辑器中。
`age-decrypt-view` 不会退出 micro，而是在临时终端标签中提示密码。

`age-decrypt-view` 只截取从 `-----BEGIN AGE ENCRYPTED FILE-----` 到 `-----END AGE ENCRYPTED FILE-----`（含标记）的内容，因此选区中夹带的明文不会写入临时文件。随后插件在 micro 的临时终端标签中运行 `age` 并提示输入私钥密码（不显示密码，按 `Ctrl-C` 可取消）。`age` 不指定 `-o`，解密后的明文只写到 stdout 管道并由插件在内存中捕获；随后关闭临时终端标签，在当前窗口横向分屏打开只读的 `[age plaintext]` 缓冲区。原选区和原缓冲区保持不变，明文不会写入临时文件、不使用 tmpfs、不写入剪贴板。临时目录中只写入密文、`age` 错误日志和退出码，回调结束后立即删除。

## 配置

- 加密后的私钥：`~/.config/age/keys.txt.age`（权限应为 `600`）
- 本机公钥：`~/.config/age/public.txt`
- 收件人别名：`~/.config/age/recipients.txt`

`recipients.txt` 每行一个收件人，格式为 `别名 公钥`。公钥可以是 age 公钥或 SSH 公钥：

```text
alice age1...
bob ssh-ed25519 AAAA... bob@example.com
```

可用环境变量覆盖路径：`AGE_CRYPT_IDENTITY`、`AGE_CRYPT_PUBLIC_KEY`、`AGE_CRYPT_RECIPIENTS`。

## 注意

`age` 1.4 生成的默认密钥是抗量子混合密钥（公钥以 `age1pq1` 开头，很长）。同一条密文不能混用抗量子公钥和传统 `age1` 公钥；需要多人同时加密时，请确保收件人公钥类型一致。
