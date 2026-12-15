#ifndef RAZER_USB_H
#define RAZER_USB_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    bool connected;
    bool is_wireless;
    uint16_t product_id;

    bool battery_valid;
    int battery_percent;   // 0..100
    uint8_t battery_raw;   // 0..255

    bool charging_valid;
    bool is_charging;

    bool dpi_valid;
    uint16_t dpi_x;
    uint16_t dpi_y;

    bool polling_valid;
    uint16_t polling_hz;   // 125, 500, 1000
} razer_status_t;

// Read full mouse status (battery, charging, DPI, polling rate)
razer_status_t razer_read_status(void);

// Lightweight background status check (battery & charging only; skips DPI/polling and exits fast if sleeping)
razer_status_t razer_read_battery_only(void);

// Set DPI (100..30000). Returns true on success.
bool razer_set_dpi(uint16_t dpi_x, uint16_t dpi_y);

// Set polling rate (125, 500, or 1000 Hz). Returns true on success.
bool razer_set_polling_rate(uint16_t hz);

// Set wireless idle sleep timeout in seconds (60..900). Returns true on success.
bool razer_set_idle_time(uint16_t seconds);

// Set mouse LED low-battery warning threshold in percent (5..25). Returns true on success.
bool razer_set_low_battery_threshold(uint8_t percent);

#endif
