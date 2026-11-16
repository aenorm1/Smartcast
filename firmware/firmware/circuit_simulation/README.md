# Circuit simulation (LTspice)

These two LTspice files check the final Smartcast circuit before it is built.

| File | What it checks |
|---|---|
| `smartcast_power.cir` | Battery → 5 V booster → Peltier on Q1 (D3) and fan on Q2 (D9), plus the Nano, at a full, typical and nearly empty battery |
| `smartcast_sensors.cir` | The voltage the pressure sensor puts on A0, both as drawn on the schematic and with the recommended wiring |

## How to run
1. Install LTspice (free, analog.com/ltspice).
2. **File → Open**. Set the file type at the bottom right to **Netlists (\*.cir)**, then open the file.
3. Click **Run** (the running-man icon).
4. Press **Ctrl+L** (View → SPICE Error Log) to see the results. To see a graph, right-click the plot window →
   **Add Traces**.

## What a pass looks like

### smartcast_power.cir
Steps are listed from the lowest battery voltage up: 1 = 3.0 V, 2 = 3.7 V, 3 = 4.2 V.

| Measurement | Expected | Pass if |
|---|---|---|
| `ipelt_peak` | about 1.5 A | Matches the Peltier's 1.5 A rating. Q1 (60 A) has plenty of margin. |
| `ipelt_avg` | about 1.05 A | The firmware's 70 % power cap is working |
| `i5v_peak` | about 1.75 A | Below the **5 V booster's** rated output current |
| `ibat_peak` | about 2.5 A (full) to almost 4 A (nearly empty) | Below the **LiPo's** rated discharge current and its protection board's limit |
| `vbat_min` | sags under load, most when nearly empty | Stays above the LiPo protection cut-off (about 2.5–3.0 V). If not, the cast shuts off early when the battery is low. |
| `vdrain_spike` | about 5.3 V | The flyback diode is working. Without it (comment out `Dfly`), the spike is tens of volts. |
| `p_q1`, `p_q2` | milliwatts to a few tens of milliwatts | The MOSFETs stay cool with a 3.3 V gate signal |
| `vgate_q1` | about 3.2 V | The 220 Ω / 10 kΩ gate network passes almost the full 3.3 V |

### smartcast_sensors.cir
| Measurement | Expected | Pass if |
|---|---|---|
| `a0_as_drawn` | up to about 5 V with no press | **Fails.** It exceeds the Nano's 3.3 V limit and can damage the pin. |
| `a0_recommended` | 0.03 V (no press) to 3.0 V (hard press) | **Passes.** It always stays below 3.3 V. |

## Assumptions to replace with real values
Edit the `.param` line at the top of `smartcast_power.cir`:
- `Rint`: battery internal resistance. 0.1 Ω is typical for a 1200 mAh pouch cell; use the datasheet value.
- `Eff`: booster efficiency (0.88 = 88 %).
- `Rpelt`: Peltier resistance. 3.33 Ω is 5 V ÷ 1.5 A.

For final checks, replace the generic MOSFET model with the real part's SPICE model from its manufacturer. The
booster is modelled as an ideal 5 V source, so check its own maximum output current and dropout on its datasheet.
