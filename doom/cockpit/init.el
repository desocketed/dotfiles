;;; init.el --- my keys, shared by Doom and the plain cockpit -*- lexical-binding: t; -*-

;; Doom loads this from config.el.  The plain cockpit (Neomacs) loads it as its
;; NEOMOON_COCKPIT_CONFIG, after evil is on; there the first part stands in for the Doom
;; modules undo, evil and lispy.

;;; Code:

(defvar evil-window-map)
(defvar lispyville-key-theme)
(defvar lispy-mode-map)
(defvar lispy-mode-map-lispy)
(defvar lispyville-mode-map)
(declare-function evil-yank "evil-commands")
(declare-function lispyville-set-key-theme "lispyville")

;;; Without Doom: its undo, evil window and lispy modules

(unless (featurep 'doom)
  ;; :emacs undo: undo-fu, persistent with undo-fu-session, M-x vundo for the tree
  (setq undo-limit 256000
        undo-strong-limit 2000000
        undo-outer-limit 36000000
        undo-fu-session-incompatible-files '("\\.gpg$" "/COMMIT_EDITMSG\\'" "/git-rebase-todo\\'"))
  (when (require 'undo-fu-session nil t)
    (undo-fu-session-global-mode 1))
  (with-eval-after-load 'evil
    (when (locate-library "undo-fu")
      (setopt evil-undo-system 'undo-fu)))

  ;; :editor evil: the extra C-w keys (SPC w is the same map in Doom)
  (winner-mode 1)
  (defun pg/window-split-and-follow ()
    "Split below and select the new window."
    (interactive)
    (select-window (split-window-below)))
  (defun pg/window-vsplit-and-follow ()
    "Split right and select the new window."
    (interactive)
    (select-window (split-window-right)))
  (with-eval-after-load 'evil
    (dolist (key `(("C-h" . evil-window-left)
                   ("C-j" . evil-window-down)
                   ("C-k" . evil-window-up)
                   ("C-l" . evil-window-right)
                   ("C-w" . other-window)
                   ("S" . pg/window-split-and-follow)
                   ("V" . pg/window-vsplit-and-follow)
                   ("H" . windmove-swap-states-left)
                   ("J" . windmove-swap-states-down)
                   ("K" . windmove-swap-states-up)
                   ("L" . windmove-swap-states-right)
                   ("C-S-w" . ace-swap-window)
                   ("m m" . delete-other-windows)
                   ("u" . winner-undo)
                   ("C-u" . winner-undo)
                   ("C-r" . winner-redo)
                   ("d" . evil-window-delete)
                   ("C-C" . ace-delete-window)
                   ("T" . tear-off-window)))
      (keymap-set evil-window-map (car key) (cdr key))))

  ;; :editor lispy: lispy in the lisps, lispyville with Doom's key theme
  (when (locate-library "lispyville")
    (autoload 'lispy-mode "lispy" nil t)
    (autoload 'lispyville-mode "lispyville" nil t)
    (dolist (hook '(emacs-lisp-mode-hook lisp-mode-hook lisp-data-mode-hook ielm-mode-hook
                                         scheme-mode-hook))
      (add-hook hook #'lispy-mode))
    (setq lispy-close-quotes-at-end-p t
          lispyville-key-theme '((operators normal) c-w (prettify insert) (atom-movement t)
                                 slurp/barf-lispy additional additional-insert))
    (add-hook 'lispy-mode-hook #'lispyville-mode)
    (with-eval-after-load 'lispyville
      (lispyville-set-key-theme))))

;;; Mine, everywhere

(with-eval-after-load 'lispy
  (dolist (key '("<backtab>" "[" "]"))
    (keymap-unset lispy-mode-map key t)
    (keymap-unset lispy-mode-map-lispy key t)))
(with-eval-after-load 'lispyville
  (keymap-unset lispyville-mode-map "<normal-state> M-a" t))

(defun yank-whole-buffer ()
  "Yank the whole buffer."
  (interactive)
  (save-excursion
    (evil-yank (point-min) (point-max)))
  (message "Yanked whole buffer"))

(with-eval-after-load 'evil
  (evil-define-key* 'normal 'global "G" #'end-of-buffer)
  (evil-define-key* 'visual 'global "v" #'er/expand-region))
;; C-. is embark-act, with Haiku's suggestions on "," where the cockpit has them;
;; C-S-. asks the manager about the thing at point
;; in every evil state too (evil's normal state has its own C-., evil-repeat-pop)
(let ((act (if (locate-library "neomoon-at-point")
               (progn (autoload 'neomoon-dwim-at-point "neomoon-at-point" nil t)
                      (autoload 'neomoon-ask-at-point "neomoon-at-point" nil t)
                      #'neomoon-dwim-at-point)
             #'embark-act))
      (ask (and (locate-library "neomoon-at-point") #'neomoon-ask-at-point)))
  (keymap-global-set "C-." act)
  ;; Shift+. arrives as C-> on most layouts; C-S-. where the keyboard sends that
  (when ask (dolist (key '("C->" "C-S-.")) (keymap-global-set key ask)))
  (with-eval-after-load 'evil
    (dolist (state '(normal visual insert motion operator replace emacs))
      (evil-define-key* state 'global (kbd "C-.") act)
      (when ask
        (dolist (key '("C->" "C-S-.")) (evil-define-key* state 'global (kbd key) ask))))))

;; SPC o w: show the Work page on the stage and select it
;; (defined before the leader bindings below: they skip a command that is not yet defined)
(defun pg/open-work ()
  "Show the Work page in the stage region and select its window."
  (interactive)
  (require 'neomoon-work)
  (neomoon-work-page)
  (pop-to-buffer "*stage work*"))

;; SPC t m: hide or show the mode line of this window only (a window parameter, so the
;; same buffer keeps its mode line in other windows)
(defun pg/toggle-mode-line ()
  "Hide the mode line of the selected window, or show it again."
  (interactive)
  (let ((window (selected-window)))
    ;; a window override goes back to the buffer's own; otherwise hide a buffer's mode
    ;; line, or give a buffer without one (transcript, board) the default mode line
    (set-window-parameter window 'mode-line-format
                          (cond ((window-parameter window 'mode-line-format) nil)
                                (mode-line-format 'none)
                                (t (default-value 'mode-line-format))))
    (force-mode-line-update)
    (message "Mode line %s" (if (eq (window-parameter window 'mode-line-format) 'none)
                                "hidden" "toggled"))))

;; SPC t c: hide or show the cursor in this buffer (point stays; hl-line shows the row)
(defun pg/toggle-cursor ()
  "Hide the cursor in this buffer, or show it again."
  (interactive)
  (if (local-variable-p 'pg/cursor-hidden)
      (progn
        (mapc #'kill-local-variable
              '(cursor-type cursor-in-non-selected-windows evil-normal-state-cursor
                evil-motion-state-cursor evil-visual-state-cursor pg/cursor-hidden))
        (hl-line-mode (if (bound-and-true-p pg/cursor-had-hl-line) 1 -1))
        (kill-local-variable 'pg/cursor-had-hl-line)
        (message "Cursor shown"))
    (setq-local pg/cursor-had-hl-line (bound-and-true-p hl-line-mode)
                pg/cursor-hidden t
                cursor-type nil
                cursor-in-non-selected-windows nil
                evil-normal-state-cursor nil
                evil-motion-state-cursor nil
                evil-visual-state-cursor nil)
    (hl-line-mode 1)
    (message "Cursor hidden (SPC t c shows it)")))

;;; Without Doom: Doom's window maximize keys and my SPC bindings (Doom has them in keybinds.el)

(unless (featurep 'doom)
  (defvar pg/window-enlarged nil "The window configuration before `pg/window-enlargen'.")
  (defun pg/window-maximize-horizontally ()
    "Make this window as wide as the frame allows."
    (interactive)
    (window-resize nil (window-max-delta nil t) t))
  (defun pg/window-enlargen ()
    "Enlarge this window as far as possible; again to restore the layout."
    (interactive)
    (if pg/window-enlarged
        (set-window-configuration (prog1 pg/window-enlarged (setq pg/window-enlarged nil)))
      (setq pg/window-enlarged (current-window-configuration))
      (maximize-window)
      (pg/window-maximize-horizontally)))
  (with-eval-after-load 'evil
    (dolist (key '(("m v" . maximize-window)
                   ("m s" . pg/window-maximize-horizontally)
                   ("o" . pg/window-enlargen)))
      (keymap-set evil-window-map (car key) (cdr key))))

  ;; Doom's :completion vertico, as I use it there
  (when (require 'vertico nil t) (vertico-mode 1))
  (when (require 'marginalia nil t) (marginalia-mode 1))
  (when (require 'orderless nil t)
    (setq completion-styles '(orderless basic)
          completion-category-defaults nil
          completion-category-overrides '((file (styles partial-completion)))))
  ;; evil: C-j / C-k walk the candidates
  (with-eval-after-load 'vertico
    (keymap-set vertico-map "C-j" #'vertico-next)
    (keymap-set vertico-map "C-k" #'vertico-previous))
  (with-eval-after-load 'embark (require 'embark-consult nil t))

  ;; Entries of the Homun leader (neomoon-leader.el); a command the cockpit lacks is skipped
  (defun pg/leader-bind (menu key label command)
    "Put COMMAND on KEY of the transient MENU, replacing what is there."
    (when (or (fboundp command) (locate-library (symbol-name command)))
      ;; a library on the load path whose autoloads were never read: transient needs it defined
      (unless (fboundp command) (autoload command (symbol-name command) nil t))
      (ignore-errors (transient-remove-suffix menu key))
      (transient-append-suffix menu (list 0 -1 -1) (list key label command))))
  (with-eval-after-load 'neomoon-leader
    (pg/leader-bind 'neomoon-leader-help "." "Helpful at point" 'helpful-at-point)
    (pg/leader-bind 'neomoon-leader-search "r" "ripgrep" 'consult-ripgrep)
    (pg/leader-bind 'neomoon-leader "p" "Treebundel" 'treebundel)
    (pg/leader-bind 'neomoon-leader "y" "Yank buffer" 'yank-whole-buffer)
    (transient-define-prefix pg/leader-code ()
      "Code (SPC c)."
      ["Code" ("h" "Inlay hints" eglot-momentary-inlay-hints)])
    (pg/leader-bind 'neomoon-leader "c" "+code" 'pg/leader-code)
    (pg/leader-bind 'neomoon-leader-toggle "c" "Cursor in this buffer" 'pg/toggle-cursor)
    (pg/leader-bind 'neomoon-leader-toggle "m" "Mode line in this window" 'pg/toggle-mode-line)
    (pg/leader-bind 'neomoon-leader-open "w" "Work page" 'pg/open-work)
    (pg/leader-bind 'neomoon-leader-open "b" "Board" 'claude-board)))

;; The compose box: 2 columns of margin on each side, on a lighter card
(defun pg/compose-margins ()
  (setq-local left-margin-width 2 right-margin-width 2)
  ;; drawn as a card: a background a shade lighter than the frame's
  (let ((bg (face-background 'default nil t)))
    (when (and (stringp bg) (color-defined-p bg))
      (face-remap-add-relative 'default :background (color-lighten-name bg 8))))
  (dolist (w (get-buffer-window-list nil nil t))
    (set-window-buffer w (current-buffer))))
(add-hook 'claude-compose-mode-hook #'pg/compose-margins)

;; No wrap arrows in the fringe, and the fringe takes the window's own background
(setq-default fringe-indicator-alist
              (assq-delete-all 'continuation (default-value 'fringe-indicator-alist)))
(setq visual-line-fringe-indicators '(nil nil))
(set-face-attribute 'fringe nil :background 'unspecified :inherit 'default)

;; Transcripts on the render core's node engine (trial since 2026-12-01; 'sections to go back)
(setopt claude-transcript-engine 'nodes)

;; Flanked layout (lab): board left, activity right, transcript and compose centred.
;; Widths as Cal set them by hand on 2026-12-01 (281-column frame).
(let ((flanks "/opt/homun/experiments/flanks/homun-flanks.el"))
  (when (file-readable-p flanks)
    (load flanks nil t)
    (setopt neomoon-layout-flanks-left-width 0.19
            neomoon-layout-flanks-right-width 0.32
            neomoon-layout-flanks-text-width 0.96
            neomoon-layout-flanks-fold-tools t)
    (if after-init-time
        (neomoon-layout-flanks-mode 1)
      (add-hook 'after-init-hook (lambda () (neomoon-layout-flanks-mode 1))))))

;; Markdown wraps at the window edge instead of truncating
(defun pg/markdown-wrap ()
  "Wrap long lines in this Markdown buffer."
  (setq-local truncate-lines nil)
  (visual-line-mode 1))
(add-hook 'markdown-mode-hook #'pg/markdown-wrap)
(add-hook 'neomoon-md-view-mode-hook #'pg/markdown-wrap)

;; Remember recently opened files
(recentf-mode 1)

;;; init.el ends here
