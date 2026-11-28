# FHEM SwitchBot Meter Pro CO2

An **unofficial, experimental FHEM user module** for reading the **SwitchBot Meter Pro CO2** over Bluetooth Low Energy (BLE) on Linux, including a Raspberry Pi 3B or Pi 4.

The module reads BLE manufacturer data through BlueZ (`bluetoothctl`) and updates FHEM readings directly. **No SwitchBot hub, cloud account, MQTT broker, Python service, or pairing is required.**

> [!WARNING]
> **Experimental / hardware testing required.** The module has not been verified with every BlueZ version or sensor firmware. It depends on the manufacturer-data output of `bluetoothctl info`, which can vary between environments.

## Features

- CO2 concentration in **ppm** (`co2`)
- Temperature in **degrees Celsius** (`temperature`)
- Relative humidity in **%** (`humidity`)
- BLE signal strength in **dBm**, when available (`rssi`)
- Configurable polling interval (default: **60 seconds**)
- Manual refresh using `set <device> refresh`
- Non-blocking operation for FHEM using `BlockingCall`
- Entirely local data collection

## Requirements

- [FHEM](https://fhem.de/) running on a Linux system (for example, Raspberry Pi OS on a Raspberry Pi 3B)
- Working Bluetooth Low Energy adapter (the Pi 3B and Pi 4 have built-in BLE)
- BlueZ with **`/usr/bin/bluetoothctl`** available
- A **SwitchBot Meter Pro CO2** sensor broadcasting BLE advertisements
- Permission for the user running FHEM to access the Bluetooth adapter

This module targets the **Meter Pro CO2**, not every SwitchBot meter or CO2 product.

## Installation

### 1. Install and check Bluetooth

On Raspberry Pi OS / Debian:

```bash
sudo apt update
sudo apt install bluez
bluetoothctl show
```

Make sure Bluetooth is powered on:

```bash
bluetoothctl power on
```

### 2. Find the sensor's BLE address

```bash
bluetoothctl --timeout 15 scan le
bluetoothctl devices
```

Look for the SwitchBot sensor and note its address (format: `AA:BB:CC:DD:EE:FF`). The device may not always advertise a recognizable name.

To inspect a candidate device:

```bash
bluetoothctl info AA:BB:CC:DD:EE:FF
```

The module looks for SwitchBot manufacturer data with company ID **`0x0969`**. No Bluetooth pairing is needed.

### 3. Install the FHEM module

From the repository directory:

```bash
sudo install -m 0644 98_SwitchBotCO2.pm /opt/fhem/FHEM/98_SwitchBotCO2.pm
```

Adjust `/opt/fhem` if FHEM is installed elsewhere. Restart FHEM from its command line:

```text
shutdown restart
```

### 4. Create the device in FHEM

In the FHEM command field, use your sensor's **actual** BLE address:

```text
define CO2 SwitchBotCO2 AA:BB:CC:DD:EE:FF
attr CO2 interval 60
attr CO2 stateFormat CO2: co2 ppm
save
```

The module starts an initial scan shortly after the device is defined.

## Configuration and commands

| Option | Description |
| --- | --- |
| `attr CO2 interval 60` | Poll every 60 seconds (default). Values below 20 seconds or invalid values fall back to 60 seconds. |
| `attr CO2 disable 1` | Disable periodic BLE scans. Set to `0` to enable them again. |
| `set CO2 refresh` | Request an immediate scan, unless disabled or a scan is already running. |
| `list CO2` | Show the device configuration and latest readings. |

A scan runs for approximately **10 seconds**, with a **22-second worker timeout**. The scan runs in an FHEM background worker so it does not block the main FHEM event loop.

## FHEM readings

| Reading | Meaning | Example |
| --- | --- | --- |
| `co2` | CO2 concentration (ppm) | `823` |
| `temperature` | Temperature (°C) | `23.4` |
| `humidity` | Relative humidity (%) | `45` |
| `rssi` | Bluetooth signal strength (dBm), if provided | `-57` |
| `state` | Latest CO2 value, scan state, or error | `823 ppm` |

These are example values, not actual sensor readings. Readings are updated after a successful scan. The sensor's own measurement/update interval may be longer than the FHEM polling interval.

### Logging and plotting (optional)

FHEM can plot these readings using its built-in `FileLog` and `SVG` modules. For example:

```text
define FileLog_CO2 FileLog ./log/CO2-%Y.log CO2:(co2|humidity):.*
```

Open the `FileLog_CO2` device in FHEM and create an SVG plot for the two readings. Use separate Y-axes for CO2 (ppm) and humidity (%).

## How it works

1. An FHEM timer triggers a worker via `BlockingCall`.
2. The worker runs `/usr/bin/bluetoothctl --timeout 10 scan le`.
3. It queries `bluetoothctl info <BLE_MAC>` and looks for SwitchBot manufacturer data (`0x0969`).
4. It decodes CO2, temperature, humidity and, if present, RSSI.
5. It updates the corresponding FHEM readings.

The advertised measurement bytes follow the [SwitchBot BLE specification](https://github.com/OpenWonderLabs/SwitchBotAPI-BLE/blob/latest/devicetypes/meter.md) for Meter Pro CO2.

## Troubleshooting

**The device remains in `waiting for BLE` or `scanning`:**

- Check that Bluetooth is enabled and that the sensor is in range.
- Run `bluetoothctl show` and `bluetoothctl --timeout 15 scan le` on the Pi.
- Inspect `list CO2` and the FHEM log for errors.

**`No device data from bluetoothctl`:**

- Confirm the BLE address is correct.
- Run `bluetoothctl info AA:BB:CC:DD:EE:FF` after a scan.
- Check whether the `fhem` service user has Bluetooth access.
- Check whether your BlueZ version exposes `ManufacturerData Key: 0x0969` in the format expected by the module.

**`No 15-byte SwitchBot CO2 manufacturer payload`:**

- The manufacturer data may be incomplete, unavailable, or formatted differently by your BlueZ version.
- Check the raw `bluetoothctl info` output and sensor compatibility.

**`BLE scan timed out`:**

- Check for Bluetooth adapter errors, permissions, or other software using the adapter.

**Values do not change on every scan:**

- BLE scans and actual CO2 measurements are different processes. The sensor may update its CO2 reading less often than FHEM polls it.

## Known limitations

- Uses the text output of `bluetoothctl`; changes between BlueZ versions can break parsing.
- Scanning and decoding have **not been validated across hardware and firmware combinations**.
- `rssi` is optional and depends on the data returned by BlueZ.
- No battery reading, firmware management, calibration, or device configuration is implemented.
- The module rejects CO2 readings outside **400–9999 ppm** and out-of-range temperature/humidity payloads; it does not verify sensor accuracy.

## Disclaimer

**This is an independent, unofficial community project. It is not developed, endorsed, supported, or affiliated with SwitchBot or the FHEM project.** All product names and trademarks belong to their respective owners.

The software is provided **as is, without warranties or guarantees of accuracy, reliability, fitness for a particular purpose, or continued compatibility**. Use it at your own risk. CO2 measurements obtained through this module **must not be relied upon as the sole basis for health, safety, life-critical, or regulatory decisions**. Verify important readings with appropriate calibrated equipment.

## References

- [FHEM — official website](https://fhem.de/)
- [FHEM command reference](https://fhem.de/commandref.html)
- [SwitchBot BLE API — meter data format](https://github.com/OpenWonderLabs/SwitchBotAPI-BLE/blob/latest/devicetypes/meter.md)
