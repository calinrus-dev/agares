#ifndef AGARES_KEYS_H
#define AGARES_KEYS_H

#include <stdint.h>

/*
 * Cross-platform normalized input events & Linux evdev key normalization.
 * Adapted from Malphas Engine's C11 PAL key map (dual-licensed MIT OR Apache-2.0).
 * Strictly fixed-width <stdint.h> types only.
 */

#define AGA_EVENT_NONE           0u
#define AGA_EVENT_POINTER_MOVE   1u
#define AGA_EVENT_POINTER_BTN    2u
#define AGA_EVENT_KEY            3u
#define AGA_EVENT_RESIZE         4u
#define AGA_EVENT_TEXT_CHAR      5u
#define AGA_EVENT_POINTER_SCROLL 6u
#define AGA_EVENT_KEY_UP         7u

#define AGA_KEY_NONE       0u
#define AGA_KEY_ESC        1u
#define AGA_KEY_ENTER      2u
#define AGA_KEY_BACKSPACE  3u
#define AGA_KEY_DELETE     4u
#define AGA_KEY_TAB        5u
#define AGA_KEY_SPACE      6u
#define AGA_KEY_LEFT       7u
#define AGA_KEY_RIGHT      8u
#define AGA_KEY_UP         9u
#define AGA_KEY_DOWN       10u
#define AGA_KEY_HOME       11u
#define AGA_KEY_END        12u
#define AGA_KEY_PGUP       13u
#define AGA_KEY_PGDN       14u
#define AGA_KEY_F5         15u

#define AGA_MOD_SHIFT      1u
#define AGA_MOD_CTRL       2u
#define AGA_MOD_ALT        4u

#define AGA_MOUSE_LEFT        1u
#define AGA_MOUSE_MIDDLE      2u
#define AGA_MOUSE_RIGHT       3u
#define AGA_MOUSE_RELEASE_BIT 0x100u

typedef struct {
    uint32_t kind;
    uint32_t code;
    float    x;
    float    y;
} AgaInputEvent;

static inline uint32_t aga_evdev_to_key(uint32_t ev) {
    switch (ev) {
        case 1u:   return AGA_KEY_ESC;
        case 2u:   return (uint32_t)'1';
        case 3u:   return (uint32_t)'2';
        case 4u:   return (uint32_t)'3';
        case 5u:   return (uint32_t)'4';
        case 6u:   return (uint32_t)'5';
        case 7u:   return (uint32_t)'6';
        case 8u:   return (uint32_t)'7';
        case 9u:   return (uint32_t)'8';
        case 10u:  return (uint32_t)'9';
        case 11u:  return (uint32_t)'0';
        case 14u:  return AGA_KEY_BACKSPACE;
        case 15u:  return AGA_KEY_TAB;
        case 16u:  return (uint32_t)'Q';
        case 17u:  return (uint32_t)'W';
        case 18u:  return (uint32_t)'E';
        case 19u:  return (uint32_t)'R';
        case 20u:  return (uint32_t)'T';
        case 21u:  return (uint32_t)'Y';
        case 22u:  return (uint32_t)'U';
        case 23u:  return (uint32_t)'I';
        case 24u:  return (uint32_t)'O';
        case 25u:  return (uint32_t)'P';
        case 28u:  return AGA_KEY_ENTER;
        case 30u:  return (uint32_t)'A';
        case 31u:  return (uint32_t)'S';
        case 32u:  return (uint32_t)'D';
        case 33u:  return (uint32_t)'F';
        case 34u:  return (uint32_t)'G';
        case 35u:  return (uint32_t)'H';
        case 36u:  return (uint32_t)'J';
        case 37u:  return (uint32_t)'K';
        case 38u:  return (uint32_t)'L';
        case 44u:  return (uint32_t)'Z';
        case 45u:  return (uint32_t)'X';
        case 46u:  return (uint32_t)'C';
        case 47u:  return (uint32_t)'V';
        case 48u:  return (uint32_t)'B';
        case 49u:  return (uint32_t)'N';
        case 50u:  return (uint32_t)'M';
        case 57u:  return AGA_KEY_SPACE;
        case 63u:  return AGA_KEY_F5;
        case 96u:  return AGA_KEY_ENTER;
        case 102u: return AGA_KEY_HOME;
        case 103u: return AGA_KEY_UP;
        case 104u: return AGA_KEY_PGUP;
        case 105u: return AGA_KEY_LEFT;
        case 106u: return AGA_KEY_RIGHT;
        case 107u: return AGA_KEY_END;
        case 108u: return AGA_KEY_DOWN;
        case 109u: return AGA_KEY_PGDN;
        case 111u: return AGA_KEY_DELETE;
        default:   return AGA_KEY_NONE;
    }
}

static inline uint32_t aga_evdev_to_ascii(uint32_t ev, uint32_t shift_down) {
    static const uint8_t num_lo[10] = {'1', '2', '3', '4', '5', '6', '7', '8', '9', '0'};
    static const uint8_t num_hi[10] = {'!', '@', '#', '$', '%', '^', '&', '*', '(', ')'};
    if (ev >= 2u && ev <= 11u) {
        return shift_down ? (uint32_t)num_hi[ev - 2u] : (uint32_t)num_lo[ev - 2u];
    }
    uint32_t k = aga_evdev_to_key(ev);
    if (k >= (uint32_t)'A' && k <= (uint32_t)'Z') {
        return shift_down ? k : (k + 32u);
    }
    switch (ev) {
        case 12u: return shift_down ? (uint32_t)'_' : (uint32_t)'-';
        case 13u: return shift_down ? (uint32_t)'+' : (uint32_t)'=';
        case 26u: return shift_down ? (uint32_t)'{' : (uint32_t)'[';
        case 27u: return shift_down ? (uint32_t)'}' : (uint32_t)']';
        case 39u: return shift_down ? (uint32_t)':' : (uint32_t)';';
        case 40u: return shift_down ? (uint32_t)'"' : (uint32_t)'\'';
        case 41u: return shift_down ? (uint32_t)'~' : (uint32_t)'`';
        case 43u: return shift_down ? (uint32_t)'|' : (uint32_t)'\\';
        case 51u: return shift_down ? (uint32_t)'<' : (uint32_t)',';
        case 52u: return shift_down ? (uint32_t)'>' : (uint32_t)'.';
        case 53u: return shift_down ? (uint32_t)'?' : (uint32_t)'/';
        case 57u: return (uint32_t)' ';
        default:  return 0u;
    }
}

static inline uint32_t aga_evdev_mod_bit(uint32_t ev) {
    if (ev == 42u || ev == 54u) return AGA_MOD_SHIFT;
    if (ev == 29u || ev == 97u) return AGA_MOD_CTRL;
    if (ev == 56u || ev == 100u) return AGA_MOD_ALT;
    return 0u;
}

#endif /* AGARES_KEYS_H */
