# Arch Linux で EWM を使う（package-vc-install）

EXWM と同じく、Emacs のパッケージとして入れて init.el で設定し、TTY から起動します。
PKGBUILD は使いません。Rust のモジュール（`ewm-core.so`）は、初めて `ewm` を読み込んだときに cargo でビルドされます（vterm と同じ方式です）。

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
- pipewire を入れない場合は、`ewm-build-cargo-arguments` から `"--features" "screencast"` を外してください。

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
挙動は `ewm-build-module-automatically` で変えられます（`ask`、`t`、`nil`）。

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

`startw` は、日本語入力用の環境変数（`XMODIFIERS=@im=ewm-xim` など）を設定してから、`emacs --fg-daemon=ewm -f ewm-start-module` を実行します。
init.el は普通に読み込まれます。`emacsclient -s ewm` で接続できます。

## PKGBUILD 版からの移行

```sh
sudo pacman -R ewm-skk-git
```

`/usr/share/emacs/site-lisp/ewm` が残っていると、古い Lisp が読み込まれることがあります。削除されたことを確認してください。
