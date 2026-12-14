# Heating (Hive receiver + thermostat on Zigbee2MQTT)

Hive boiler receiver and Hive thermostat, both paired directly to Zigbee2MQTT. There is no Hive hub in use:
the old hub, at 192.168.1.111 on the LAN, was unplugged on 12 Dec 2026. Keep it unplugged.
Home Assistant decides when the boiler runs, based on the Sonoff radiator valves (TRVs).

## Devices

| Zigbee2MQTT name | Model | IEEE | Firmware date | Role |
|---|---|---|---|---|
| `boiler receiver` | Hive SLR1b (Computime), mains, router | `0x001e5e0902319411` | 2019-06-18 | Switches the boiler (endpoint 5) |
| `hallway thermostat` | Hive SLT3b (Computime), battery | `0x001e5e09022418c3` | 2023-08-09 | Feeds the receiver its room temperature (endpoint 9) |
| `living room / bedroom / hallway / kitchen radiator` | Sonoff TRVZB | | | Call for heat |

Firmware can't be updated via Zigbee2MQTT (no Hive images). Only the Hive hub and cloud can update it.

## How control works

- HA automation **"Boiler follows radiator valves"** (`boiler_follows_valves`, in
  `docker/config/homeassistant/automations.yaml`) publishes to `zigbee2mqtt/boiler receiver/set`:
  - on: `{"system_mode": "heat", "temperature_setpoint_hold": 1, "occupied_heating_setpoint": 25}`
  - off: `{"system_mode": "off", "temperature_setpoint_hold": 0}`

  It re-asserts every 5 minutes and at HA start. These match the "manual" and "off" examples on the
  [Zigbee2MQTT SLR1b page](https://www.zigbee2mqtt.io/devices/SLR1b.html). Send them as **one combined payload**.
- HA automation **"Radiator valves: HA decides open/closed"** (`radiator_valve_commands`) opens a valve when the room is at or below
  `target - heat_on_deficit` (0.5) and closes it at `target`. **While the boiler is already firing** (receiver `hvac_action: heating`) the
  deficit drops to 0.01, so a room that is anywhere below its target opens and warms up on the boiler run that is happening anyway
  (added 14 Dec 2026). It also re-evaluates the moment the receiver starts or stops. Side effect: a living room or bedroom valve opened this way
  counts as "calling for heat" in the boiler automation (by day), so the boiler runs on until that room reaches its target.
- The receiver itself decides whether to fire. It compares the setpoint (25) with its `local_temperature`.
- Hermes' daily health check (`projects/health-check/health_check.py`) alerts if the valves call for heat
  but the receiver doesn't fire.

## The thermostat link is essential

The receiver has **no temperature sensor**. `local_temperature` comes from the thermostat, which sends it
**directly to the receiver** over Zigbee. That traffic never passes through Zigbee2MQTT.
Zigbee2MQTT itself only gets the thermostat's battery level.
Both devices must be members of the Zigbee2MQTT network, and the thermostat must be linked to the receiver.

Without a working thermostat link, the receiver **accepts every command but won't fire**. It reports
`system_mode: heat`, setpoint 25 and hold on, but `running_state` stays `idle`.
Stand-alone mode does not get around this. Online reports say the same: zigbee2mqtt issue #8167, and the
HA community thread "Hive SLT3b and SLR1b via ZHA pairing never completes".

**9 min 40 s bursts = no thermostat.** After any contact (receiver restart or button press, thermostat reset),
the receiver heats for exactly 9:40 waiting to hear from its thermostat, then gives up.
Lights go green, then red. Don't mistake a burst for a fix.

**Health indicators:**

| Device | Healthy | Broken |
|---|---|---|
| Receiver `local_temperature` | Changes every few minutes | Frozen at one value, or 21 (the default after a reset) |
| Receiver light | Green | Red: lost its thermostat |
| Thermostat | Announces itself once after joining, then stays quiet | Re-announces every 30 s in Zigbee2MQTT, screen says "searching" |

## Fix / re-setup procedure (worked 12 Dec 2026)

Do it in one go: the thermostat must be reset while the receiver is freshly paired and still flashing amber.
You don't need to remove the devices from Zigbee2MQTT: both rejoin over their old entries and keep their names.

1. Make sure the Hive hub is unplugged.
2. Turn manual heating off at the receiver.
3. Take a battery out of the thermostat; take the thermostat to the boiler.
4. Power-cycle the receiver at the boiler isolation switch (about 10 s off).
5. At the receiver: hold **Central heating** until the light is pink/white, then release (stand-alone mode).
6. Open joining in Zigbee2MQTT (max 254 s):
   ```bash
   docker exec mosquitto mosquitto_pub -t zigbee2mqtt/bridge/request/permit_join -m '{"time":254}'
   ```
7. Hold **Central heating** again until it **flashes amber**. The receiver rejoins Zigbee2MQTT within a minute.
8. Straight away: put the thermostat battery back, then factory-reset it. Hold **Menu + Back** until the countdown
   finishes, then pick a language (if it asks for schedules, set Heat → Manual). It rejoins Zigbee2MQTT
   (`device_announce` in the log). Re-open joining if it has expired.
9. **Immediately bind the thermostat to the receiver**, while the thermostat is still awake from joining.
   This was the missing step; it fails with `bindRsp` timeouts if the thermostat is asleep:
   ```bash
   docker exec mosquitto mosquitto_pub -t zigbee2mqtt/bridge/request/device/bind \
     -m '{"from":"hallway thermostat","from_endpoint":9,"to":"boiler receiver","to_endpoint":5,"clusters":["hvacThermostat",64768]}'
   ```
   The log should show `Successfully bound cluster 'hvacThermostat'` and `'64768'`.
10. Verify over **15 minutes**:
    - `local_temperature` updates more than once (on 12 Dec the first fresh reading arrived 1 s after the bind)
    - `running_state` stays `heat` past 9:40 from the receiver's restart while HA calls for heat
    - the light stays green
11. If the names ever change (e.g. after a remove), rename them back to `boiler receiver` and `hallway thermostat`.
    The HA automation, the health check and the bind command use those exact names.

If this fails, the next steps are:
- pair both devices back to the Hive hub with the Hive app, to test the hardware and get firmware updates;
- or replace the receiver with a plain Zigbee relay on the boiler's call-for-heat terminals.

## Incident: Dec 2026, boiler stopped firing

From Zigbee2MQTT and HA logs:

- **27 Nov**: original setup. The receiver was paired to Zigbee2MQTT at 12:04 and the thermostat (factory reset) joined at 12:07.
  The receiver got its first temperature 11 s later. Live temperatures followed every few minutes.
- **1 Dec, 19:36**: last temperature from the thermostat to the receiver (18.92 °C, then frozen).
  At 21:11 the thermostat also stopped its hourly check-ins with Zigbee2MQTT. Cause unknown.
  The Hive hub was still powered on the LAN at the time.
- **8 Dec, 13:06**: the Zigbee adapter disconnected; Zigbee2MQTT restarted at 13:19. The receiver still switched normally afterwards.
- **8 Dec, 15:44:57**: the receiver dropped to `idle` on its own. HA's history confirms no command was sent.
  It never fired properly again. HA's 06:00 starts on 9, 10 and 11 Dec all failed.
- **8 to 11 Dec**: repeated receiver re-pairs and stand-alone resets changed nothing (slow amber flash).
  Pressing the receiver button gave 9:40 bursts.
- **11 Dec, 16:20**: thermostat factory reset on its own. One temperature reading (18.69 °C), then a 9:40 burst only.
  The thermostat re-announced every 30 s, then fell off the network ("not connected"). The receiver light went red.
- **12 Dec, ~10:15**: Hive hub unplugged. A bind attempt failed: the thermostat wasn't on the network.
  The thermostat was reset and rejoined (10:27), and the bind succeeded. But it was still "searching",
  and after a receiver power-cycle it gave another 9:40 burst (10:30 to 10:39).
- **12 Dec, 10:54 to 10:56**: **fixed** with the full procedure above.
  Receiver re-paired 10:54:49, thermostat reset and rejoined 10:55:48, bind 10:55:54.
  The receiver got 19.05 °C at 10:55:55, then 19.3, 19.17 and 19.07. It was still heating past 11:04.
  The thermostat announced once and then went quiet.

Ruled out along the way: Zigbee signal (link quality normal), HA automations, the payload format
(matches the Zigbee2MQTT docs), the receiver's clock (correct to the second), and its built-in weekly schedule
(Hive default: 06:30 → 20 °C, 08:30 off, 16:30 → 20 °C, 22:00 off; no failure times matched).

## Useful commands

```bash
# Receiver state changes (temperature, running state):
docker logs --since 2h zigbee2mqtt 2>&1 | sed -E 's/\x1b\[[0-9;]*m//g' | grep "zigbee2mqtt/boiler receiver'" \
  | sed -E 's/^\[([^]]+)\].*"local_temperature":([0-9.]+).*"running_state":"([a-z]+)".*/\1 t=\2 \3/' | uniq -f2

# Read an attribute straight from the receiver (result appears in the zigbee2mqtt log as "Read result"):
docker exec mosquitto mosquitto_pub -t 'zigbee2mqtt/boiler receiver/set' \
  -m '{"read":{"cluster":"hvacThermostat","attributes":["localTemp"]}}'
```

Older logs: `docker/config/zigbee2mqtt/log/<start-date>/`. Zigbee2MQTT logs at info level, which
records failed commands but **not** successful ones. For what HA sent, query the HA recorder DB
(`call_service` events).
