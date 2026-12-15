#include "razer_usb.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define RAZER_VID 0x1532
#define VIPER_V2_PRO_WIRED_PID 0x00a5
#define VIPER_V2_PRO_WIRELESS_PID 0x00a6

typedef struct __attribute__((packed)) {
    uint8_t status;
    uint8_t transaction_id;
    uint16_t remaining_packets;
    uint8_t protocol_type;
    uint8_t data_size;
    uint8_t command_class;
    uint8_t command_id;
    uint8_t arguments[80];
    uint8_t crc;
    uint8_t reserved;
} razer_report_t;

static uint8_t calc_crc(const razer_report_t *report) {
    const uint8_t *bytes = (const uint8_t *)report;
    uint8_t crc = 0;
    for (int i = 2; i < 88; i++) {
        crc ^= bytes[i];
    }
    return crc;
}

static razer_report_t make_report(uint8_t tx_id, uint8_t cmd_class, uint8_t cmd_id, uint8_t data_size) {
    razer_report_t r;
    memset(&r, 0, sizeof(r));
    r.status = 0x00;
    r.transaction_id = tx_id;
    r.remaining_packets = 0x0000;
    r.protocol_type = 0x00;
    r.data_size = data_size;
    r.command_class = cmd_class;
    r.command_id = cmd_id;
    return r;
}

static int send_and_recv(IOUSBDeviceInterface **dev, razer_report_t *req, razer_report_t *resp) {
    req->crc = calc_crc(req);

    IOUSBDevRequest usb_req;
    memset(&usb_req, 0, sizeof(usb_req));
    usb_req.bmRequestType = USBmakebmRequestType(kUSBOut, kUSBClass, kUSBInterface);
    usb_req.bRequest = 0x09;   // HID SET_REPORT
    usb_req.wValue = 0x0300;   // Feature report, ID 0
    usb_req.wIndex = 0x0000;
    usb_req.wLength = sizeof(razer_report_t);
    usb_req.pData = req;

    IOReturn kr = (*dev)->DeviceRequest(dev, &usb_req);
    if (kr != kIOReturnSuccess) {
        return -1;
    }

    for (int attempt = 0; attempt < 6; attempt++) {
        usleep(55000); // 55ms wait for wireless roundtrip
        memset(resp, 0, sizeof(*resp));

        IOUSBDevRequest usb_resp;
        memset(&usb_resp, 0, sizeof(usb_resp));
        usb_resp.bmRequestType = USBmakebmRequestType(kUSBIn, kUSBClass, kUSBInterface);
        usb_resp.bRequest = 0x01;   // HID GET_REPORT
        usb_resp.wValue = 0x0300;
        usb_resp.wIndex = 0x0000;
        usb_resp.wLength = sizeof(razer_report_t);
        usb_resp.pData = resp;

        kr = (*dev)->DeviceRequest(dev, &usb_resp);
        if (kr != kIOReturnSuccess) {
            return -1;
        }

        if (resp->status == 0x02) {
            return 0; // Success
        }
        if (resp->status != 0x01) {
            return resp->status;
        }
    }
    return resp->status;
}

static int xfer_with_tx_fallback(IOUSBDeviceInterface **dev, uint8_t cmd_class, uint8_t cmd_id,
                                 uint8_t data_size, const uint8_t *args, size_t args_len,
                                 razer_report_t *resp) {
    const uint8_t tx_ids[] = {0x1F, 0xFF, 0x3F};
    int last_status = -1;
    for (size_t i = 0; i < sizeof(tx_ids); i++) {
        razer_report_t req = make_report(tx_ids[i], cmd_class, cmd_id, data_size);
        if (args && args_len > 0 && args_len <= sizeof(req.arguments)) {
            memcpy(req.arguments, args, args_len);
        }
        last_status = send_and_recv(dev, &req, resp);
        if (last_status == 0) {
            return 0;
        }
    }
    return last_status;
}

typedef struct {
    IOUSBDeviceInterface **dev;
    bool opened;
    uint16_t pid;
} razer_handle_t;

static bool open_viper_device(razer_handle_t *out) {
    memset(out, 0, sizeof(*out));
    CFMutableDictionaryRef matching = IOServiceMatching(kIOUSBDeviceClassName);
    if (!matching) {
        return false;
    }

    io_iterator_t iter = 0;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter);
    if (kr != KERN_SUCCESS) {
        return false;
    }

    bool found = false;
    io_service_t service;
    while ((service = IOIteratorNext(iter))) {
        // Lightweight IORegistry property pre-check before allocating IOCFPlugInInterface
        SInt32 regVid = 0, regPid = 0;
        CFTypeRef vidProp = IORegistryEntryCreateCFProperty(service, CFSTR("idVendor"), kCFAllocatorDefault, 0);
        if (vidProp) {
            if (CFGetTypeID(vidProp) == CFNumberGetTypeID()) {
                CFNumberGetValue((CFNumberRef)vidProp, kCFNumberSInt32Type, &regVid);
            }
            CFRelease(vidProp);
        }
        if (regVid != RAZER_VID) {
            IOObjectRelease(service);
            continue;
        }
        CFTypeRef pidProp = IORegistryEntryCreateCFProperty(service, CFSTR("idProduct"), kCFAllocatorDefault, 0);
        if (pidProp) {
            if (CFGetTypeID(pidProp) == CFNumberGetTypeID()) {
                CFNumberGetValue((CFNumberRef)pidProp, kCFNumberSInt32Type, &regPid);
            }
            CFRelease(pidProp);
        }
        if (regPid != VIPER_V2_PRO_WIRELESS_PID && regPid != VIPER_V2_PRO_WIRED_PID) {
            IOObjectRelease(service);
            continue;
        }

        IOCFPlugInInterface **plugIn = NULL;
        SInt32 score = 0;
        kr = IOCreatePlugInInterfaceForService(service, kIOUSBDeviceUserClientTypeID,
                                               kIOCFPlugInInterfaceID, &plugIn, &score);
        IOObjectRelease(service);
        if (kr != KERN_SUCCESS || !plugIn) {
            continue;
        }

        IOUSBDeviceInterface **dev = NULL;
        HRESULT res = (*plugIn)->QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID),
                                                (LPVOID *)&dev);
        (*plugIn)->Release(plugIn);
        if (res != 0 || !dev) {
            continue;
        }

        UInt16 vid = 0, pid = 0;
        (*dev)->GetDeviceVendor(dev, &vid);
        (*dev)->GetDeviceProduct(dev, &pid);

        if (vid == RAZER_VID && (pid == VIPER_V2_PRO_WIRELESS_PID || pid == VIPER_V2_PRO_WIRED_PID)) {
            IOReturn open_res = (*dev)->USBDeviceOpen(dev);
            out->dev = dev;
            out->opened = (open_res == kIOReturnSuccess);
            out->pid = pid;
            found = true;
            break;
        }

        (*dev)->Release(dev);
    }

    IOObjectRelease(iter);
    return found;
}

static void close_viper_device(razer_handle_t *h) {
    if (!h || !h->dev) return;
    if (h->opened) {
        (*h->dev)->USBDeviceClose(h->dev);
    }
    (*h->dev)->Release(h->dev);
    h->dev = NULL;
    h->opened = false;
}

static razer_status_t razer_read_status_internal(bool full_query) {
    razer_status_t st;
    memset(&st, 0, sizeof(st));

    razer_handle_t h;
    if (!open_viper_device(&h)) {
        return st;
    }

    st.connected = true;
    st.product_id = h.pid;
    st.is_wireless = (h.pid == VIPER_V2_PRO_WIRELESS_PID);

    razer_report_t resp;

    // 1. Battery level
    if (xfer_with_tx_fallback(h.dev, 0x07, 0x80, 0x02, NULL, 0, &resp) == 0) {
        uint8_t raw = resp.arguments[1];
        // Note: when mouse is sleeping, dongle sometimes returns 0x00 with status 0x02
        if (raw > 0) {
            st.battery_valid = true;
            st.battery_raw = raw;
            int pct = (int)llround(((double)raw / 255.0) * 100.0);
            if (pct < 0) pct = 0;
            if (pct > 100) pct = 100;
            st.battery_percent = pct;
        }
    }

    // Fast exit during background poll when wireless mouse is sleeping
    if (!full_query && !st.battery_valid && st.is_wireless) {
        close_viper_device(&h);
        return st;
    }

    // 2. Charging status
    if (xfer_with_tx_fallback(h.dev, 0x07, 0x84, 0x02, NULL, 0, &resp) == 0) {
        st.charging_valid = true;
        st.is_charging = (resp.arguments[1] != 0);
    }

    if (!full_query) {
        close_viper_device(&h);
        return st;
    }

    // 3. Active DPI (NOSTORE 0x00, fallback VARSTORE 0x01)
    uint8_t dpi_arg = 0x00;
    uint16_t dx = 0, dy = 0;
    if (xfer_with_tx_fallback(h.dev, 0x04, 0x85, 0x07, &dpi_arg, 1, &resp) == 0) {
        dx = ((uint16_t)resp.arguments[1] << 8) | resp.arguments[2];
        dy = ((uint16_t)resp.arguments[3] << 8) | resp.arguments[4];
    }
    if (dx == 0 && dy == 0) {
        dpi_arg = 0x01;
        if (xfer_with_tx_fallback(h.dev, 0x04, 0x85, 0x07, &dpi_arg, 1, &resp) == 0) {
            dx = ((uint16_t)resp.arguments[1] << 8) | resp.arguments[2];
            dy = ((uint16_t)resp.arguments[3] << 8) | resp.arguments[4];
        }
    }
    if (dx > 0 || dy > 0) {
        st.dpi_valid = true;
        st.dpi_x = dx;
        st.dpi_y = dy;
    }

    // 4. Polling rate
    if (xfer_with_tx_fallback(h.dev, 0x00, 0x85, 0x01, NULL, 0, &resp) == 0) {
        uint8_t pr = resp.arguments[0];
        if (pr == 0x01) {
            st.polling_valid = true;
            st.polling_hz = 1000;
        } else if (pr == 0x02) {
            st.polling_valid = true;
            st.polling_hz = 500;
        } else if (pr == 0x08) {
            st.polling_valid = true;
            st.polling_hz = 125;
        }
    }

    close_viper_device(&h);
    return st;
}

razer_status_t razer_read_status(void) {
    return razer_read_status_internal(true);
}

razer_status_t razer_read_battery_only(void) {
    return razer_read_status_internal(false);
}

bool razer_set_dpi(uint16_t dpi_x, uint16_t dpi_y) {
    if (dpi_x < 100) dpi_x = 100;
    if (dpi_x > 30000) dpi_x = 30000;
    if (dpi_y < 100) dpi_y = 100;
    if (dpi_y > 30000) dpi_y = 30000;

    razer_handle_t h;
    if (!open_viper_device(&h)) {
        return false;
    }

    uint8_t args[7] = {
        0x01, // VARSTORE (persist in mouse memory)
        (uint8_t)((dpi_x >> 8) & 0xFF),
        (uint8_t)(dpi_x & 0xFF),
        (uint8_t)((dpi_y >> 8) & 0xFF),
        (uint8_t)(dpi_y & 0xFF),
        0x00,
        0x00
    };
    razer_report_t resp;
    int st = xfer_with_tx_fallback(h.dev, 0x04, 0x05, 0x07, args, sizeof(args), &resp);

    // Also update NOSTORE (0x00) to guarantee immediate active sensor update
    args[0] = 0x00;
    int st2 = xfer_with_tx_fallback(h.dev, 0x04, 0x05, 0x07, args, sizeof(args), &resp);

    close_viper_device(&h);
    return (st == 0 || st2 == 0);
}

bool razer_set_polling_rate(uint16_t hz) {
    uint8_t code = 0;
    if (hz == 1000) code = 0x01;
    else if (hz == 500) code = 0x02;
    else if (hz == 125) code = 0x08;
    else return false;

    razer_handle_t h;
    if (!open_viper_device(&h)) {
        return false;
    }

    razer_report_t resp;
    int st = xfer_with_tx_fallback(h.dev, 0x00, 0x05, 0x01, &code, 1, &resp);
    close_viper_device(&h);
    return (st == 0);
}

bool razer_set_idle_time(uint16_t seconds) {
    if (seconds < 60) seconds = 60;
    if (seconds > 900) seconds = 900;

    razer_handle_t h;
    if (!open_viper_device(&h)) {
        return false;
    }

    uint8_t args[2] = {
        (uint8_t)((seconds >> 8) & 0xFF),
        (uint8_t)(seconds & 0xFF)
    };
    razer_report_t resp;
    int st = xfer_with_tx_fallback(h.dev, 0x07, 0x03, 0x02, args, sizeof(args), &resp);
    close_viper_device(&h);
    return (st == 0);
}

bool razer_set_low_battery_threshold(uint8_t percent) {
    if (percent < 5) percent = 5;
    if (percent > 25) percent = 25;

    razer_handle_t h;
    if (!open_viper_device(&h)) {
        return false;
    }

    uint8_t raw = (uint8_t)llround(((double)percent / 100.0) * 255.0);
    if (raw < 0x0C) raw = 0x0C;
    if (raw > 0x3F) raw = 0x3F;

    razer_report_t resp;
    int st = xfer_with_tx_fallback(h.dev, 0x07, 0x01, 0x01, &raw, 1, &resp);
    close_viper_device(&h);
    return (st == 0);
}
