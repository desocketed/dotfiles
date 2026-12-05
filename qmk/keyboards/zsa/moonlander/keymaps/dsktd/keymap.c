#include QMK_KEYBOARD_H
#include "raw_hid.h"
#include "protocol.h"
#include "usb_device_state.h"

#define LOCK_KEYCOLOR RGB_PURPLE
#define WS_KEYCOLOR RGB_RED // legacy event_WORKSPACE bitmask
// Per-workspace states (event_WORKSPACES); an empty workspace shows as a dim letter.
#define WS_OCCUPIED_KEYCOLOR RGB_BLUE
#define WS_FOCUSED_KEYCOLOR RGB_WHITE
#define WS_URGENT_KEYCOLOR RGB_RED
#define WS_VISIBLE_KEYCOLOR 0xA0, 0x60, 0xFF // active on another display: lavender
#define WS_DIM_FACTOR 128                    // of 255, for an unfocused display
#define WS_URGENT_PULSE_MS 1500              // a full period of the urgent pulse
// The workspace colours are these defaults until the host sends event_PALETTE.

// Each layer has one hue, shared by its live keys and by the key that holds it on the base layer.
#define BASE_KEYCOLOR 0xFF, 0xFF, 0xFF
#define SYMB_KEYCOLOR 0x00, 0xC8, 0xFF
#define PAIR_KEYCOLOR 0xB0, 0x00, 0xB0
#define NUMB_KEYCOLOR 0xFF, 0xD0, 0x00
#define MDIA_KEYCOLOR 0x00, 0xFF, 0x40
#define PAIR_BRACKET_KEYCOLOR 0x00, 0xC0, 0xFF // pair layer: ( ) [ ] { }
#define PAIR_ANGLE_KEYCOLOR 0x40, 0x40, 0xFF   // pair layer: < >
#define PAIR_DASH_KEYCOLOR 0xFF, 0xE0, 0x00    // pair layer: - _
#define BASE_DIM 38                             // of 255 (15%): the letters of the base layer
#define MOD_KEYCOLOR 0x00, 0x30, 0x18           // base layer: modifiers, dim green

// Every host overlay (workspaces, media, palette, status) is dropped after this
// long without any packet, leaving the plain keymap lighting.
#define HOST_TIMEOUT_MS 5000

// Game/chat balance strip (event_BALANCE) on the media layer's top row: the current step is
// shown at full brightness, the others dimmed, blending from game to chat.
#define BALANCE_GAME_KEYCOLOR 0x00, 0x80, 0xFF
#define BALANCE_CHAT_KEYCOLOR 0xFF, 0x40, 0x00
#define BALANCE_DIM_FACTOR 40 // of 255

// Status strip (event_STATUS) on the right half's top row, on every layer but the media one,
// which shows the balance there. Pulse and blink are animated here.
#define STATUS_PULSE_MS 2000 // a full period
#define STATUS_PULSE_MIN 64  // of 255, the dimmest point of a pulse
#define STATUS_BLINK_MS 250  // half a period: 2 Hz
// A volume change lights the volume bar on every layer for this long.
#define VOLUME_FLASH_MS 1000
// While the desktop is locked (event_LOCK) the board breathes instead of its normal lighting.
#define LOCK_BREATH_MS 4000
#define LOCK_MAX_BRIGHTNESS 40 // of 255

#define MAX_VOLUME 5

enum layers {
    L_QWRTY,
    L_SYMB,
    L_NUMB,
    L_MDIA,
    L_PAIR, // proposal: bracket pairs mirrored on the home row, held on the right thumb
    L_COUNT,
};

enum custom_keycodes {
    VOL_1 = SAFE_RANGE,
    VOL_2,
    VOL_3,
    VOL_4,
    VOL_5,
    BAL_1,
    BAL_2,
    BAL_3,
    BAL_4,
    BAL_5,
    BAL_6,
    BAL_7,
};

// clang-format off
const uint16_t PROGMEM keymaps[][MATRIX_ROWS][MATRIX_COLS] = {
    [L_QWRTY] = LAYOUT(
        KC_GRV,  KC_1,    KC_2,    KC_3,    KC_4,   KC_5,    KC_6,           KC_EQL,     KC_6,   KC_7,    KC_8,    KC_9,    KC_0,    KC_MINS,
        KC_TAB,  KC_Q,    KC_W,    KC_E,    KC_R,   KC_T,    KC_Y,           MO(L_NUMB), KC_Y,   KC_U,    KC_I,    KC_O,    KC_P,    KC_BSLS,
        KC_LALT, KC_A,    KC_S,    KC_D,    KC_F,   KC_G,    MO(L_SYMB),     MO(L_MDIA), KC_H,   KC_J,    KC_K,    KC_L,    KC_SCLN, KC_QUOT,
        KC_LSFT, KC_Z,    KC_X,    KC_C,    KC_V,   KC_B,                                KC_N,   KC_M,    KC_COMM, KC_DOT,  KC_SLSH, KC_RSFT,
        KC_LCTL, _______, _______, KC_DOWN, KC_UP,           KC_ESC,         KC_ESC,             KC_LEFT, KC_RGHT, KC_LBRC, KC_RBRC, KC_LCTL,
                                            KC_SPC, KC_LGUI, KC_BSPC,        MO(L_PAIR), KC_ESC, KC_ENT
    ),

    [L_SYMB] = LAYOUT(
        KC_ESC,  KC_F1,   KC_F2,   KC_F3,   KC_F4,   KC_F5,   KC_F6,       KC_F5,   KC_F6,   KC_F7,   KC_F8,   KC_F9,   KC_F10,  KC_F11,
        _______, _______, _______, _______, _______, _______, _______,     _______, KC_LPRN, KC_RPRN, KC_LBRC, KC_RBRC, _______, KC_F12,
        _______, _______, _______, _______, _______, _______, _______,     _______, KC_LEFT, KC_DOWN, KC_UP,   KC_RGHT, _______, KC_PGUP,
        _______, _______, _______, _______, _______, _______,                       KC_MINS, KC_PLUS, KC_LCBR, KC_RCBR, _______, KC_PGDN,
        _______, _______, _______, _______, _______,          RM_NEXT,     RM_TOGG,          KC_EQL,  _______, _______, _______, _______,
                                            RM_VALD, RM_VALU, KC_DEL,      _______, RM_HUED, KC_DEL
    ),

    [L_MDIA] = LAYOUT(
        _______, _______, _______, _______, _______,     _______,     _______,     BAL_1,   BAL_2,   BAL_3,   BAL_4, BAL_5,   BAL_6,   BAL_7,
        _______, MS_BTN1, MS_UP,   MS_BTN2, _______,     _______,     _______,     KC_MPRV, KC_MPLY, KC_MNXT, VOL_4, _______, _______, QK_BOOT,
        _______, MS_LEFT, MS_DOWN, MS_RGHT, KC_PSCR,     _______,     _______,     _______, _______, _______, VOL_3, _______, _______, _______,
        _______, _______, _______, _______, _______,     _______,                           _______, _______, VOL_2, _______, _______, _______,
        _______, _______, _______, _______, _______,                  _______,     _______,          _______, VOL_1, _______, _______, _______,
                                            _______, _______, _______,     _______, _______, _______
    ),

    [L_NUMB] = LAYOUT(
        _______, _______, _______, _______, _______,     _______,     _______,     _______, _______, _______, _______, _______, _______, _______,
        _______, _______, _______, _______, _______,     _______,     _______,     _______, KC_P7,   KC_P8,   KC_P9,   KC_PPLS, _______, _______,
        _______, _______, _______, _______, _______,     _______,     _______,     _______, KC_P4,   KC_P5,   KC_P6,   KC_PMNS, _______, _______,
        _______, _______, _______, _______, _______,     _______,                           KC_P1,   KC_P2,   KC_P3,   KC_PAST, _______, _______,
        _______, _______, _______, _______, _______,                  _______,     _______,          KC_P0,   KC_PDOT, KC_PSLS, _______, _______,
                                            _______, _______, _______,     _______, _______, _______
    ),

    // Option A of the symbol proposal: pairs mirror across the split, on the home row.
    [L_PAIR] = LAYOUT(
        _______, _______, _______, _______, _______, _______, _______,     _______, _______, _______, _______, _______, _______, _______,
        _______, KC_CIRC, KC_EXLM, KC_AT,   KC_HASH, KC_DLR,  _______,     _______, KC_EQL,  KC_PLUS, KC_PIPE, KC_GRV,  _______, _______,
        _______, KC_LT,   KC_LBRC, KC_LCBR, KC_LPRN, KC_UNDS, _______,     _______, KC_MINS, KC_RPRN, KC_RCBR, KC_RBRC, KC_GT,   _______,
        _______, KC_TILD, KC_BSLS, KC_AMPR, KC_ASTR, KC_PERC,                       _______, _______, _______, _______, _______, _______,
        _______, _______, _______, _______, _______,          _______,     _______,          _______, _______, _______, _______, _______,
                                            _______, _______, _______,     _______, _______, _______
    ),
};
// clang-format on

// LED indices (matrix positions) for the lighting below. Which keys light on a layer is read
// from the keymap itself, not listed here.
// Previous, play/pause, next (event_MEDIA_KEYS order).
static const uint8_t media_keys[MEDIA_KEY_COUNT] = {66, 62, 57};
static const uint8_t workspace_keys[]            = {6, 11, 16, 21, 7, 12, 17, 22};
// Lowest to highest volume step.
static const uint8_t volume_keys[] = {55, 54, 53, 52, 51};

static bool    media_keys_seen = false;
static rgb_t   media_colors[MEDIA_KEY_COUNT];
static uint8_t workspace_mask        = 0;
static bool    workspace_states_seen = false;
static uint8_t workspace_states[WORKSPACE_COUNT];
static bool    workspace_dim[WORKSPACE_COUNT];
static rgb_t   workspace_colors[] = {
    [workspace_EMPTY] = {0, 0, 0}, [workspace_OCCUPIED] = {WS_OCCUPIED_KEYCOLOR}, [workspace_FOCUSED] = {WS_FOCUSED_KEYCOLOR}, [workspace_URGENT] = {WS_URGENT_KEYCOLOR}, [workspace_VISIBLE] = {WS_VISIBLE_KEYCOLOR},
};
static const rgb_t workspace_default_colors[] = {
    [workspace_EMPTY] = {0, 0, 0}, [workspace_OCCUPIED] = {WS_OCCUPIED_KEYCOLOR}, [workspace_FOCUSED] = {WS_FOCUSED_KEYCOLOR}, [workspace_URGENT] = {WS_URGENT_KEYCOLOR}, [workspace_VISIBLE] = {WS_VISIBLE_KEYCOLOR},
};
static uint8_t workspace_dim_factor = WS_DIM_FACTOR;
static uint8_t current_volume       = 0;
static uint32_t volume_changed      = 0;
static bool     volume_flashing     = false;
// LED indices of the right half's top row, from the split outwards (matrix [6,0] to [6,6]):
// the balance strip on the media layer and the status strip elsewhere.
static const uint8_t balance_keys[BALANCE_KEY_COUNT] = {65, 61, 56, 51, 46, 41, 36};
static rgb_t         status_colors[STATUS_SLOTS];
static uint8_t       status_modes[STATUS_SLOTS];
static uint8_t       balance_key                     = 0;
static bool          balance_seen                    = false;
// Presses per layer and matrix position since the host last read them (saturating).
#define USAGE_TOTAL (L_COUNT * MATRIX_ROWS * MATRIX_COLS)
static uint16_t usage_counts[USAGE_TOTAL];
// Presses while a modifier is held, per modifier mask and matrix position (saturating).
static uint16_t mod_counts[MOD_MASKS * MATRIX_ROWS * MATRIX_COLS];
// Taps, holds and misfires of dual-role keys per matrix position, by dual_kind (saturating).
static uint16_t dual_counts[dual_KINDS * MATRIX_ROWS * MATRIX_COLS];
static uint16_t dual_last_tap[MATRIX_ROWS][MATRIX_COLS];
static uint16_t dual_hold_start[MATRIX_ROWS][MATRIX_COLS];
static bool     dual_holding[MATRIX_ROWS][MATRIX_COLS];
// Entries into each layer, then time with it the highest layer in 100 ms units (saturating).
#define LAYER_COUNT L_COUNT
static uint16_t layer_counts[2 * LAYER_COUNT];
static uint8_t  layer_now   = 0;
static uint16_t layer_since = 0;
static bool     lock_active = false;
static uint32_t host_received = 0;
static bool     host_active   = false;

static void send_balance(uint8_t key) {
    uint8_t buffer[32] = {event_BALANCE_SET, key, BALANCE_KEY_COUNT};
    raw_hid_send(buffer, sizeof(buffer));
}

static void flash_volume(uint8_t volume) {
    current_volume  = volume;
    volume_changed  = timer_read32();
    volume_flashing = true;
}

static void send_volume(uint8_t volume) {
    uint8_t buffer[32] = {event_VOLUME, volume, MAX_VOLUME};
    raw_hid_send(buffer, sizeof(buffer));
    flash_volume(volume);
}

static void send_layer(uint8_t layer) {
    uint8_t buffer[32] = {event_LAYER_NOW, layer};
    raw_hid_send(buffer, sizeof(buffer));
}

static void count_up(uint16_t *counter, uint16_t by) {
    *counter = *counter > UINT16_MAX - by ? UINT16_MAX : *counter + by;
}

// Credit the time since the last change to the layer that was on top.
static void layer_account(void) {
    uint16_t now = timer_read();
    count_up(&layer_counts[LAYER_COUNT + layer_now], (uint16_t)(now - layer_since) / LAYER_TIME_UNIT_MS);
    // Keep the remainder: advance by whole units only.
    layer_since += (uint16_t)(now - layer_since) / LAYER_TIME_UNIT_MS * LAYER_TIME_UNIT_MS;
}

static void layer_changed(layer_state_t state, layer_state_t default_state) {
    uint8_t layer = get_highest_layer(state | default_state);
    if (layer != layer_now && layer < LAYER_COUNT) {
        layer_account();
        layer_now = layer;
        count_up(&layer_counts[layer], 1);
        send_layer(layer);
    }
}

layer_state_t layer_state_set_user(layer_state_t state) {
    layer_changed(state, default_layer_state);
    return state;
}

layer_state_t default_layer_state_set_user(layer_state_t state) {
    layer_changed(layer_state, state);
    return state;
}

// Count taps, holds and misfires of mod-tap and layer-tap keys.
static void count_dual(keyrecord_t *record) {
    uint8_t  row = record->event.key.row, col = record->event.key.col;
    uint16_t time = record->event.time;
    uint16_t base = row * MATRIX_COLS + col;
    if (record->event.pressed) {
        if (record->tap.count > 0) {
            bool again = dual_last_tap[row][col] && (uint16_t)(time - dual_last_tap[row][col]) < DUAL_MISFIRE_MS;
            count_up(&dual_counts[(again ? dual_MISFIRE : dual_TAP) * MATRIX_ROWS * MATRIX_COLS + base], 1);
            dual_last_tap[row][col] = time ? time : 1;
        } else {
            count_up(&dual_counts[dual_HOLD * MATRIX_ROWS * MATRIX_COLS + base], 1);
            dual_hold_start[row][col] = time;
            dual_holding[row][col]    = true;
        }
    } else if (dual_holding[row][col]) {
        dual_holding[row][col] = false;
        // The press time is the original one, so a hold lasts at least TAPPING_TERM.
        if ((uint16_t)(time - dual_hold_start[row][col]) < TAPPING_TERM + DUAL_MISFIRE_MS) {
            count_up(&dual_counts[dual_MISFIRE * MATRIX_ROWS * MATRIX_COLS + base], 1);
        }
    }
}

void raw_hid_receive(uint8_t *data, uint8_t length) {
    host_received = timer_read32();
    host_active   = true;
    switch (data[0]) {
        case event_MEDIA_KEYS: {
            uint8_t colors[MEDIA_KEY_COUNT][3];
            if (decode_media_keys(data, length, colors)) {
                for (uint8_t key = 0; key < MEDIA_KEY_COUNT; key++) {
                    media_colors[key] = (rgb_t){colors[key][0], colors[key][1], colors[key][2]};
                }
                media_keys_seen = true;
            }
            break;
        }

        case event_WORKSPACE:
            workspace_mask = data[1];
            break;

        case event_WORKSPACES:
            workspace_states_seen = decode_workspaces(data, length, workspace_states, workspace_dim) || workspace_states_seen;
            break;

        case event_PALETTE: {
            uint8_t colors[workspace_VISIBLE + 1][3];
            uint8_t dim;
            if (decode_palette(data, length, colors, &dim)) {
                for (uint8_t state = 0; state <= workspace_VISIBLE; state++) {
                    workspace_colors[state] = (rgb_t){colors[state][0], colors[state][1], colors[state][2]};
                }
                workspace_dim_factor = dim;
            }
            break;
        }

        case event_STATUS: {
            uint8_t colors[STATUS_SLOTS][3];
            if (decode_status(data, length, colors, status_modes)) {
                for (uint8_t slot = 0; slot < STATUS_SLOTS; slot++) {
                    status_colors[slot] = (rgb_t){colors[slot][0], colors[slot][1], colors[slot][2]};
                }
            }
            break;
        }

        case event_BALANCE:
            balance_seen = decode_balance(data, length, &balance_key) || balance_seen;
            break;

        case event_USAGE_REQUEST: {
            uint8_t packet[32] = {0};
            if (encode_usage(usage_counts, USAGE_TOTAL, data[1], packet)) {
                raw_hid_send(packet, sizeof(packet));
            }
            break;
        }

        case event_MOD_REQUEST: {
            uint8_t packet[32] = {0};
            if (encode_counts(event_MOD, mod_counts, sizeof(mod_counts) / sizeof(mod_counts[0]), data[1], packet)) {
                raw_hid_send(packet, sizeof(packet));
            }
            break;
        }

        case event_DUAL_REQUEST: {
            uint8_t packet[32] = {0};
            if (encode_counts(event_DUAL, dual_counts, sizeof(dual_counts) / sizeof(dual_counts[0]), data[1], packet)) {
                raw_hid_send(packet, sizeof(packet));
            }
            break;
        }

        case event_LAYER_REQUEST: {
            uint8_t packet[32] = {0};
            layer_account();
            if (encode_counts(event_LAYER, layer_counts, sizeof(layer_counts) / sizeof(layer_counts[0]), data[1], packet)) {
                raw_hid_send(packet, sizeof(packet));
            }
            break;
        }

        case event_LOCK:
            decode_flag(data, length, event_LOCK, &lock_active);
            break;

        case event_VOLUME:
            flash_volume(MIN(data[1], MAX_VOLUME));
            break;
    }
}

// Forget everything the host drove, back to the keymap's own lighting.
static void host_release(void) {
    host_active           = false;
    media_keys_seen       = false;
    workspace_mask        = 0;
    workspace_states_seen = false;
    balance_seen          = false;
    lock_active           = false;
    memset(status_modes, status_OFF, sizeof(status_modes));
    memcpy(workspace_colors, workspace_default_colors, sizeof(workspace_colors));
    workspace_dim_factor = WS_DIM_FACTOR;
    current_volume       = 0;
    volume_flashing      = false;
}

static rgb_t scaled(rgb_t color, uint8_t factor) {
    return (rgb_t){color.r * factor / 255, color.g * factor / 255, color.b * factor / 255};
}

// Triangle wave of `period` ms: 0 up to 255 and back.
static uint8_t triangle(uint32_t period) {
    uint32_t phase = timer_read32() % period;
    uint32_t wave  = phase < period / 2 ? phase : period - phase;
    return 255 * wave / (period / 2);
}

static rgb_t layer_hue(uint8_t layer) {
    switch (layer) {
        case L_SYMB:
            return (rgb_t){SYMB_KEYCOLOR};
        case L_PAIR:
            return (rgb_t){PAIR_KEYCOLOR};
        case L_NUMB:
            return (rgb_t){NUMB_KEYCOLOR};
        case L_MDIA:
            return (rgb_t){MDIA_KEYCOLOR};
        default:
            return (rgb_t){BASE_KEYCOLOR};
    }
}

static bool is_letter(uint16_t keycode) {
    return keycode >= KC_A && keycode <= KC_Z;
}

static bool is_modifier(uint16_t keycode) {
    return keycode >= KC_LCTL && keycode <= KC_RGUI;
}

// The pair layer's pairs get their own colours; its other symbols the layer's hue.
static rgb_t pair_color(uint16_t keycode) {
    switch (keycode) {
        case KC_LBRC:
        case KC_RBRC:
        case KC_LCBR:
        case KC_RCBR:
        case KC_LPRN:
        case KC_RPRN:
            return (rgb_t){PAIR_BRACKET_KEYCOLOR};
        case KC_LT:
        case KC_GT:
            return (rgb_t){PAIR_ANGLE_KEYCOLOR};
        case KC_MINS:
        case KC_UNDS:
            return (rgb_t){PAIR_DASH_KEYCOLOR};
        default:
            return layer_hue(L_PAIR);
    }
}

// Light the keys `layer` defines, read from the keymap: on a layer above the base, every key
// that is not transparent, in the layer's hue. On the base layer the letters are dim, the
// modifiers dim green and the keys that hold a layer in that layer's hue.
static void light_layer(uint8_t layer) {
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        for (uint8_t col = 0; col < MATRIX_COLS; col++) {
            uint8_t  led     = g_led_config.matrix_co[row][col];
            uint16_t keycode = pgm_read_word(&keymaps[layer][row][col]);
            if (led == NO_LED || keycode == KC_TRNS || keycode == KC_NO) {
                continue;
            }
            rgb_t color;
            if (layer != L_QWRTY) {
                color = layer == L_PAIR ? pair_color(keycode) : layer_hue(layer);
            } else if (IS_QK_MOMENTARY(keycode)) {
                color = layer_hue(QK_MOMENTARY_GET_LAYER(keycode));
            } else if (is_modifier(keycode)) {
                color = (rgb_t){MOD_KEYCOLOR};
            } else if (is_letter(keycode)) {
                color = scaled((rgb_t){BASE_KEYCOLOR}, BASE_DIM);
            } else {
                continue;
            }
            rgb_matrix_set_color(led, color.r, color.g, color.b);
        }
    }
}

static void light_workspaces(void) {
    const rgb_t letter = scaled((rgb_t){BASE_KEYCOLOR}, BASE_DIM);
    for (uint8_t ws = 0; ws < ARRAY_SIZE(workspace_keys); ws++) {
        rgb_t color = letter;
        if (workspace_states_seen) {
            if (workspace_states[ws] != workspace_EMPTY) {
                color = workspace_colors[workspace_states[ws]];
                if (workspace_dim[ws]) {
                    color = scaled(color, workspace_dim_factor);
                }
                if (workspace_states[ws] == workspace_URGENT) {
                    color = scaled(color, 80 + triangle(WS_URGENT_PULSE_MS) * 175 / 255);
                }
            }
        } else if (workspace_mask & (0x80 >> ws)) {
            color = (rgb_t){WS_KEYCOLOR};
        }
        rgb_matrix_set_color(workspace_keys[ws], color.r, color.g, color.b);
    }
}

static void light_media(void) {
    for (uint8_t key = 0; key < MEDIA_KEY_COUNT; key++) {
        if (media_keys_seen) {
            rgb_matrix_set_color(media_keys[key], media_colors[key].r, media_colors[key].g, media_colors[key].b);
        }
    }
}

static void light_balance(void) {
    if (!balance_seen) {
        return;
    }
    for (uint8_t key = 0; key < BALANCE_KEY_COUNT; key++) {
        // Blend from game (key 0) to chat (last key) in steps of 1/6.
        uint8_t     step   = BALANCE_KEY_COUNT - 1;
        const rgb_t game   = {BALANCE_GAME_KEYCOLOR};
        const rgb_t chat   = {BALANCE_CHAT_KEYCOLOR};
        uint16_t    bright = key == balance_key ? 255 : BALANCE_DIM_FACTOR;
        rgb_matrix_set_color(balance_keys[key], (game.r * (step - key) + chat.r * key) / step * bright / 255, (game.g * (step - key) + chat.g * key) / step * bright / 255, (game.b * (step - key) + chat.b * key) / step * bright / 255);
    }
}

static void light_status(void) {
    for (uint8_t slot = 0; slot < STATUS_SLOTS; slot++) {
        uint8_t level;
        switch (status_modes[slot]) {
            case status_SOLID:
                level = 255;
                break;
            case status_PULSE:
                level = STATUS_PULSE_MIN + triangle(STATUS_PULSE_MS) * (255 - STATUS_PULSE_MIN) / 255;
                break;
            case status_BLINK:
                level = (timer_read32() / STATUS_BLINK_MS) % 2 == 0 ? 255 : 0;
                break;
            default:
                continue;
        }
        rgb_t color = scaled(status_colors[slot], level);
        rgb_matrix_set_color(balance_keys[slot], color.r, color.g, color.b);
    }
}

// Return false for the plain RGB matrix effect (nothing is lit by this function).
static bool base_indicators(void) {
    rgb_matrix_set_color_all(0, 0, 0);
    uint8_t layer = get_highest_layer(layer_state);
    if (layer >= L_COUNT) {
        return false;
    }
    light_layer(layer);
    if (layer == L_QWRTY) {
        light_workspaces();
        light_media();
    } else if (layer == L_MDIA) {
        light_media();
        light_balance();
    }
    if (volume_flashing) {
        if (timer_elapsed32(volume_changed) < VOLUME_FLASH_MS) {
            const rgb_t color = layer_hue(L_MDIA);
            for (uint8_t step = 0; step < current_volume; step++) {
                rgb_matrix_set_color(volume_keys[step], color.r, color.g, color.b);
            }
        } else {
            volume_flashing = false;
        }
    }
    if (layer != L_MDIA) {
        light_status();
    }
    return true;
}

bool rgb_matrix_indicators_user(void) {
    if (host_active && (usb_device_state_get_configure_state() != USB_DEVICE_STATE_CONFIGURED || timer_elapsed32(host_received) > HOST_TIMEOUT_MS)) {
        host_release();
    }
    bool base = base_indicators();
    if (lock_active) {
        // Triangle wave over LOCK_BREATH_MS, in the lock colour.
        uint8_t     level = LOCK_MAX_BRIGHTNESS * triangle(LOCK_BREATH_MS) / 255;
        const rgb_t col   = {LOCK_KEYCOLOR};
        rgb_matrix_set_color_all(col.r * level / 255, col.g * level / 255, col.b * level / 255);
        base = true;
        // The strip is urgent: it stays lit over the locked board.
        if (get_highest_layer(layer_state) != L_MDIA) {
            light_status();
        }
    }
    return base;
}

bool process_record_user(uint16_t keycode, keyrecord_t *record) {
    if (IS_KEYEVENT(record->event) && (IS_QK_MOD_TAP(keycode) || IS_QK_LAYER_TAP(keycode))) {
        count_dual(record);
    }
    if (record->event.pressed && IS_KEYEVENT(record->event)) {
        uint8_t  layer = layer_switch_get_layer(record->event.key);
        uint16_t index = (layer * MATRIX_ROWS + record->event.key.row) * MATRIX_COLS + record->event.key.col;
        if (layer < L_COUNT && usage_counts[index] < UINT16_MAX) {
            usage_counts[index]++;
        }
        uint8_t mask = mod_mask(get_mods());
        if (mask) {
            count_up(&mod_counts[(mask * MATRIX_ROWS + record->event.key.row) * MATRIX_COLS + record->event.key.col], 1);
        }
    }
    switch (keycode) {
        case BAL_1 ... BAL_7:
            if (record->event.pressed) {
                send_balance(keycode - BAL_1);
            }
            return false;

        case VOL_1 ... VOL_5:
            if (record->event.pressed) {
                send_volume(keycode - VOL_1 + 1);
                return false;
            }
            break;
    }
    return true;
}
