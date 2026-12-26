;;; $DOOMDIR/config.el -*- lexical-binding: t; -*-

(use-package! kdl-mode
  :defer t
  :config
  ;; Disable kdl-mode automatically turning on because it causes hard freeze of Emacs.
  (setq auto-mode-alist (remove '("\\.kdl\\'" . kdl-mode) auto-mode-alist)))

;; Place your private configuration here! Remember, you do not need to run 'doom
;; sync' after modifying this file!

;; Some functionality uses this to identify you, e.g. GPG configuration, email
;; clients, file templates and snippets. It is optional.
;; (setq user-full-name "John Doe"
;;       user-mail-address "john@doe.com")

;; Doom exposes five (optional) variables for controlling fonts in Doom:
;;
;; - `doom-font' -- the primary font to use
;; - `doom-variable-pitch-font' -- a non-monospace font (where applicable)
;; - `doom-big-font' -- used for `doom-big-font-mode'; use this for
;;   presentations or streaming.
;; - `doom-symbol-font' -- for symbols
;; - `doom-serif-font' -- for the `fixed-pitch-serif' face
;;
;; See 'C-h v doom-font' for documentation and more examples of what they
;; accept. For example:
;;
;;(setq doom-font (font-spec :family "Fira Code" :size 12 :weight 'semi-light)
;;      doom-variable-pitch-font (font-spec :family "Fira Sans" :size 13))
;;
;; If you or Emacs can't find your font, use 'M-x describe-font' to look them
;; up, `M-x eval-region' to execute elisp code, and 'M-x doom/reload-font' to
;; refresh your font settings. If Emacs still can't find your font, it likely
;; wasn't installed correctly. Font issues are rarely Doom issues!

;; There are two ways to load a theme. Both assume the theme is installed and
;; available. You can either set `doom-theme' or manually load a theme with the
;; `load-theme' function. This is the default:
(setq doom-theme 'modus-vivendi)

;; This determines the style of line numbers in effect. If set to `nil', line
;; numbers are disabled. For relative line numbers, set this to `relative'.
(setq display-line-numbers-type 'relative)
(setq scroll-margin 10) ;; Scroll buffer when point is 15 lines from edge of window

;; Wrap long lines; truncating is opt-in per buffer with `toggle-truncate-lines'
(setq-default truncate-lines nil)
(setq org-startup-truncated nil)

;; If you use `org' and don't want your org files in the default location below,
;; change `org-directory'. It must be set before org loads!
(setq org-directory "~/.org/")


;; Whenever you reconfigure a package, make sure to wrap your config in an
;; `with-eval-after-load' block, otherwise Doom's defaults may override your
;; settings. E.g.
;;
;;   (with-eval-after-load 'PACKAGE
;;     (setq x y))
;;
;; The exceptions to this rule:
;;
;;   - Setting file/directory variables (like `org-directory')
;;   - Setting variables which explicitly tell you to set them before their
;;     package is loaded (see 'C-h v VARIABLE' to look them up).
;;   - Setting doom variables (which start with 'doom-' or '+').
;;
;; Here are some additional functions/macros that will help you configure Doom.
;;
;; - `load!' for loading external *.el files relative to this one
;; - `add-load-path!' for adding directories to the `load-path', relative to
;;   this file. Emacs searches the `load-path' when you load packages with
;;   `require' or `use-package'.
;; - `map!' for binding new keys
;;
;; To get information about any of these functions/macros, move the cursor over
;; the highlighted symbol at press 'K' (non-evil users must press 'C-c c k').
;; This will open documentation for it, including demos of how they are used.
;; Alternatively, use `C-h o' to look up a symbol (functions, variables, faces,
;; etc).
;;
;; You can also try 'gd' (or 'C-c c d') to jump to their definition and see how
;; they are implemented.

;; (load! "~/workspaces/treebundel/treebund.el/treebundel.el")

;;; load! af
(load! "cockpit/init.el")
(load! "keybinds.el")
(load! "notes.el")
(when (daemonp) (require 'magit))

;;; treebundel
;; Here and at hass and hass-dash: a machine without the package skips its part, where
;; a missing one ended the load of this file
(use-package! treebundel
  :if (locate-library "treebundel")
  :init
  (map! :leader :desc "Treebundel" "p" #'treebundel)
  :config
  (defun pg/treebundel-magit (workspace project)
    "Open magit in WORKSPACE/PROJECT."
    (interactive (when-let* ((workspace (car (transient-scope transient-current-command)))
                             (project (cdr (transient-scope transient-current-command))))
                   (list workspace project)))
    (let ((magit-display-buffer-function #'magit-display-buffer-fullframe-status-v1))
      (magit-status-setup-buffer (treebundel-project-path workspace project))))

  (defun pg/opened-new-workspace ()
    (find-file (treebundel-workspace-path (treebundel-current-workspace))))

  (defun pg/open-new-project (project-path)
    (when-let* ((workspace (treebundel-current-workspace project-path))
                (project (treebundel--project-of project-path)))
      (require 'magit nil t)
      (let ((magit-display-buffer-function #'magit-display-buffer-fullframe-status-v1))
        (magit-status-setup-buffer (treebundel-project-path workspace project)))))
  (setopt treebundel-project-open-function #'pg/open-new-project)

  (defun pg/treebundel-toggle-root ()
    "Switch `treebundel-workspace-root' between ~/workspaces/ and ~/claude/."
    (interactive)
    (setopt treebundel-workspace-root
            (if (string= (file-name-as-directory (expand-file-name treebundel-workspace-root))
                         (expand-file-name "~/workspaces/")) "~/claude/" "~/workspaces/"))
    (message "Treebundel root: %s" treebundel-workspace-root))
  (map! :leader :desc "Treebundel root toggle" "P" #'pg/treebundel-toggle-root))

;;; Window dividers
;; Doom's 1px bottom divider is too thin to grab with the mouse
(setq window-divider-default-bottom-width 6)

;;; Unbind weird emacs defaults
(map! :map (global-map help-quick-use-map) "TAB" nil)

;;; puni
(use-package! puni
  :init
  (defun pg/puni-change-line ()
    (interactive)
    (call-interactively #'puni-kill-line)
    (evil-insert 0))

  (puni-global-mode 1)

  :config
  (unbind-key (kbd "C-k") puni-mode-map)
  (evil-define-key* 'normal puni-mode-map
    (kbd "C") #'pg/puni-change-line
    (kbd "D") #'puni-kill-line)

  ;; Interferes with keybind some vertico menus
  (after! vertico
    (add-hook 'vertico-mode-hook (lambda () (puni-mode 0)))))

;;; Flycheck
(after! flycheck
  (evil-define-key* 'normal flycheck-mode-map
    (kbd "C-k") #'("prev error" . flycheck-previous-error)
    (kbd "C-j") #'("next error" . flycheck-next-error)))

;;; Tree
(after! (nerd-icons neotree)
  (setq neo-theme 'nerd-icons))

(use-package! outli
  :init
  (map! :n "<tab>" nil) ;; Allow heading toggle with TAB
  (map! :m "<tab>" nil) ;; Allow heading toggle with TAB
  (add-hook! 'emacs-lisp-mode-hook #'outli-mode))

(use-package! hass
  :if (locate-library "hass")
  :defer 60
  :init
  ;; hass-host is machine-specific: set it in local.el
  (setq hass-insecure t)
  (setq hass--debug t)
  (setq hass--debug-ignore '("EVENT" "HTTP"))

  (defun pg/hass-call-service ()
    (interactive)
    (map! :n "M-a" #'hass-call-service)
    (message "Connected to hass")
    (remove-hook 'hass-loaded-hook #'pg/hass-call-service)
    (call-interactively #'hass-call-service))

  ;; (setq hass-dash-layouts (concat (file-name-concat (file-truename (expand-file-name user-emacs-directory)))))

  ;; hass-mode starts on the first M-a, once the API key is read
  (map! :n "M-a"
        (lambda () (interactive)
          (add-hook 'hass-loaded-hook #'pg/hass-call-service)
          (message "Connecting to hass...")
          (setq hass-apikey (auth-source-pass-get 'secret "home/hass/emacs-apikey"))
          (hass-mode 1))))

(use-package! hass-dash
  :if (locate-library "hass-dash")
  :defer t)

(after! eglot
  (defun pg/eglot-managed-mode-hook ()
    (eglot-inlay-hints-mode -1))
  (add-hook! 'eglot-managed-mode-hook #'pg/eglot-managed-mode-hook))

(remove-hook 'savehist-additional-variables 'kill-ring)

(use-package! nushell-mode
  :if (executable-find "nufmt")
  :init
  (after! apheleia
    (add-to-list 'apheleia-formatters '(nufmt "nufmt" "--stdin"))))

;; Kitty keyboard protocol in terminal frames (neomacsclient -t). kkp only
;; talks to tty terminals, so graphical frames are left alone.
(use-package! kkp
  :hook (tty-setup . global-kkp-mode))

;; Drag files out of dired into other Wayland apps (pgtk build); M-drag moves
(after! dired
  (setq dired-mouse-drag-files t)
  ;; Evil's down-mouse-1 (evil-mouse-drag-region) shadows dired's drag handler
  (map! :map dired-mode-map :nvm [down-mouse-1] #'dired-mouse-drag))

;;; claude-transcript
;; Lives in the Homun checkout (container/emacs): in the cockpit's container that is
;; $CLAUDE_EMACS_CONF, on a host the directory ~/.local/bin/homun links into
(when-let* ((dir (seq-find #'file-directory-p
                           (list (or (getenv "CLAUDE_EMACS_CONF") "/opt/homun/emacs")
                                 (expand-file-name "container/emacs"
                                                   (file-name-directory
                                                    (file-truename "~/.local/bin/homun")))))))
  (add-to-list 'load-path dir))
;; The cockpit's `load file' also takes files from a development checkout of Homun and
;; from brp-emacs
(after! neomoon-api
  (dolist (dir (cons "~/claude/brp-emacs"
                     (file-expand-wildcards "~/claude/_tools/*/container/emacs")))
    (add-to-list 'neomoon-api-load-roots dir)))
(use-package! claude-transcript
  :commands claude-transcript
  :config
  ;; Plain g stays evil's prefix (gg); refresh is gr like magit
  (map! :map claude-transcript-mode-map
        :n "TAB" #'magit-section-toggle
        :n "<backtab>" #'magit-section-cycle-global
        :n "n" #'magit-section-forward
        :n "p" #'magit-section-backward
        :n "^" #'magit-section-up
        :n "RET" #'claude-transcript-visit
        :n "w" #'claude-transcript-copy
        :n "gr" #'claude-transcript-refresh
        :n "q" #'quit-window))

;;; Homun cockpit
(defun pg/homun-cockpit ()
  "Focus or open the Homun cockpit, served by the container's Emacs daemon."
  (interactive)
  (let ((script (expand-file-name "~/.config/niri/mine/focus-or-spawn-cockpit.sh"))
        (socket (expand-file-name "~/claude/.services/emacs/socket")))
    (cond ((file-executable-p script) (call-process script nil 0 nil))
          ((file-exists-p socket)
           (call-process (or (executable-find "neomacsclient") "emacsclient")
                         nil 0 nil "-s" socket "-n" "-c" "--eval" "(claude-cockpit)"))
          (t (user-error "Homun is not running here")))))
(map! :leader :desc "Homun cockpit" "o c" #'pg/homun-cockpit)

;;; Local (machine-specific, gitignored, see local.el.example)
(load! "local" nil t)
