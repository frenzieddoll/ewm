# Arch Linux で EWM を使う（package-vc-install）

EXWM と同じく、Emacs のパッケージとして入れて init.el で設定し、TTY から起動します。
Rust のモジュール（`ewm-core.so`）は、初めて `ewm` を読み込んだときに cargo でビルドされます（vterm と同じ方式です）。

PKGBUILD（`ewm-skk-git`）で入れる方法も残しています。どちらか片方だけを入れてください。
両方あると、PKGBUILD 版のモジュールに package-vc 版の Lisp が混ざって読み込まれることがあります。

## 1. システムのパッケージ（pacman）

```sh
sudo pacman -S --needed \
    emacs-wayland \
    rust clang pkgconf \
    wayland libxkbcommon libinput libdrm libdisplay-info seatd \
    mesa libglvnd glib2 systemd-libs pipewire
# 必要に応じて
sudo pacman -S --needed xorg-xwayland wl-clipboard grim slurp
```

- `emacs-wayland` は PGTK 版の Emacs です。EWM はこれが必要です。
- `rust` と `clang` はモジュールのビルドに使います。ビルド後も、ewm を更新したときの再ビルドに必要です。
- ビルドの引数は PKGBUILD と同じ `cargo build --release --locked --features screencast` です。画面共有（PipeWire）が要らなければ、`ewm-build-cargo-arguments` から `"--features" "screencast"` を外せます。

## 2. Emacs のパッケージ

init.el に書きます。依存している XELB（ewm-xim で使用）は GNU ELPA から自動で入ります。

```elisp
(unless (package-installed-p 'ewm)
  (package-vc-install
   '(ewm :url "https://github.com/frenzieddoll/ewm"
         :branch "skk"
         :lisp-dir "lisp")))
```

Emacs 30 以降の use-package なら、次のようにも書けます。

```elisp
(use-package ewm
  :vc (:url "https://github.com/frenzieddoll/ewm" :branch "skk"
       :lisp-dir "lisp" :rev :newest))
```

ewm-skk を使う場合は、MELPA から `ddskk` も入れてください。ewm 本体は DDSKK に依存しません。

## 3. モジュールのビルド

次のどちらかでビルドされます。初回は数分かかります。

- 普通の Emacs で `M-x ewm-build-module` を実行する（おすすめ。ビルドの出力は `*ewm-build*` に出ます）。
- そのまま下の手順で起動する。ewm を読み込んだ時点でモジュールが無ければ、その場でビルドします。

`M-x package-vc-upgrade` で ewm を更新して compositor のソースが新しくなった場合は、次に起動したときにモジュールを作り直します。
`ewm-build-cargo-arguments` を変えた場合も、次に起動したときに作り直すか聞きます（最後にビルドしたときの引数は `lisp/ewm-core.so.args` に記録されます）。
挙動は `ewm-build-module-automatically` で変えられます（`ask`、`t`、`nil`）。
startw で起動したときのように、まだ質問できない daemon の中では、`ask` でも聞かずにビルドします。前もって普通の Emacs で `M-x ewm-build-module` を実行しておけば、起動時にビルドが走ることはありません。

## 4. 起動

TTY にログインして `startw` を実行します（EXWM の `startx` にあたります）。

```sh
install -Dm755 ~/.emacs.d/elpa/ewm/arch/startw ~/.local/bin/startw
```

tty1 にログインしたら自動で起動したい場合は、`~/.bash_profile` に次を書きます。

```sh
if [[ -z $WAYLAND_DISPLAY && $(tty) == /dev/tty1 ]]; then
    exec startw
fi
```

`startw` は、日本語入力用の環境変数（`XMODIFIERS=@im=ewm-xim` など）を設定してから Emacs を起動します。`emacsclient -s ewm` で接続できます。

別のセッションがすでに動いているときに試す場合は、`EWM_DAEMON_NAME=ewm-test startw` のようにサーバー名を変えてください。同じ名前だと、daemon は最初のフレームを作った直後に終了します（エラーの文面はそのフレームに出るので、TTY には何も出ません）。

- package-vc 版：`emacs --fg-daemon=ewm -f ewm-start-module`。init.el（と early-init.el）は普通に読み込まれます。
- PKGBUILD 版（`/usr/lib/ewm/libewm_core.so` がある場合）：以前と同じく `emacs -Q … -l ewm -l ~/.emacs.d/init.el -f ewm-start-module`。PKGBUILD は `/usr/bin/startw` も入れます。

## 画面共有（screencast）

ブラウザや OBS からの画面共有は、xdg-desktop-portal-gnome と PipeWire を経由します。

1. 必要なパッケージとポータルの設定。
   ```sh
   sudo pacman -S --needed xdg-desktop-portal-gnome wireplumber
   systemctl --user enable --now wireplumber
   install -Dm644 ~/.emacs.d/elpa/ewm/resources/ewm-portals.conf \
       ~/.config/xdg-desktop-portal/ewm-portals.conf
   ```
2. モジュールは初期設定で screencast 付きでビルドされます。PKGBUILD 版も screencast 付きでビルドし、`ewm-portals.conf` を `/usr/share/xdg-desktop-portal/` に入れます（1. のパッケージは optdepends です）。

gnome のポータルは `graphical-session.target` の中でしか起動しません。startw は Emacs が動いているあいだ、この target を立ち上げておきます（`ewm-graphical-session-<名前>` という unit を使います）。
画面共有に必要なパッケージや `ewm-portals.conf` が無いと、startw は起動時に警告を出します。警告は TTY（EWM を終了すると見えます）と journal（`journalctl --user -t startw`）に出ます。EWM 自体はそのまま起動します。
ログインしてから startw より前にポータルが起動していた場合は、`systemctl --user restart xdg-desktop-portal` で起動し直してください。

## PKGBUILD 版から package-vc 版への移行

```sh
sudo pacman -R ewm-skk-git
```

`/usr/lib/ewm` と `/usr/share/emacs/site-lisp/ewm` が消えたことを確認してください。残っていると、startw は PKGBUILD 版として起動します。

## PKGBUILD で入れる場合

```sh
cd arch && makepkg -si
```

この場合、init.el に `:vc` の設定は要りません。
