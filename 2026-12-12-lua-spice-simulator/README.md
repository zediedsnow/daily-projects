# spark — a SPICE circuit simulator in pure Lua

**spark** reads ordinary SPICE netlists and runs DC operating points, DC sweeps,
AC small-signal sweeps and transient analysis. It covers resistors, capacitors, inductors with
mutual coupling, independent and controlled sources, diodes, Gummel-Poon BJTs and
level-1 MOSFETs. It is about 2,500 lines of Lua 5.4 with no dependencies: the
matrix solvers, device models, timestep control and SVG plotter are all in this folder.

![examples rendered by spark](screenshot.png)

*Four of the example decks, simulated by spark and plotted with its own SVG writer.*

## Why it's interesting

The device models are written from the same equations as **ngspice-42**, so the results
can be compared with ngspice number for number. A differential fuzzer builds random circuits,
runs them through both simulators and compares every node voltage and branch current:

| check | result |
|---|---|
| 1,000 random linear circuits (R, L, C, V, I, E, G, F, H), OP + 21-point DC sweep + 46-point AC sweep | **1,000 / 1,000 agree** to 1e-6 relative (901k values, worst 3% of the tolerance) |
| 1,500 random nonlinear circuits (diodes with breakdown, BJTs with VAF/IKF/ISE/RB/RE/RC, MOSFETs with body effect, all with junction capacitances) | **1,439 agree** to 1e-6 relative (1.31M values); the breakdown below accounts for the rest |
| Device Jacobians vs. central finite differences, 12,000 random bias points in every region | worst relative error 1.3e-4 (the finite-difference noise floor) |
| Transient vs. ngspice: RC, RLC, transformer, bridge rectifier, BJT amplifier, CMOS ring oscillator, PWL clipper | waveforms within 4e-4 of the signal swing; ring-oscillator period equal to **1e-7** after 119 cycles, using 79,563 timesteps where ngspice uses 79,664 |
| Closed-form answers: RC charging and an LC tank over 10 cycles | 2.7 µV and 0.2 mV maximum error |
| 4th-order Butterworth (two Sallen-Key stages, op-amp macro model) | −3.010 dB at 1 kHz and −80.03 dB at 10 kHz (ideal: −3.010 and −80.00) |

**When the two simulators disagree, the fuzzer works out which one is wrong.** It puts each
answer back into the circuit equations with no Newton limiting and measures how far
Kirchhoff's current law is from balancing. If a device has internal nodes from parasitic
resistances, it solves those nodes first with the external voltages held fixed. For AC
mismatches it also asks ngspice (`show all`) at what bias it actually evaluated each transistor.
Results for the 1,500 nonlinear circuits:

* **1,439 agree** within 1e-6 relative.
* **10 differ slightly** (1.2× to 8× the tolerance). In every one of these, spark's answer balances KCL to about 1e-16 A, while ngspice's stopped at its convergence tolerance (up to 4.5e-8 A).
* **5 ngspice answers break KCL**, by amounts from 3e-3 A up to 8e293 A. ngspice's `DEVlimvds`/`DEVfetlim` change MOSFET voltages without setting its `noncon` flag. So Newton can report convergence while a bulk junction is still forward biased by tens of volts. spark counts every limiting step as non-convergence.
* **3 ngspice AC results used the wrong bias.** For the same reason, ngspice built its small-signal model at a stale bias, for example `vds = 2 V` when the terminals give −0.03 V. In those runs spark's AC follows the real operating point.
* **6 circuits have several valid DC solutions.** Both answers satisfy KCL to better than 1e-11 A; the circuits are bistable.
* **6 differences no classifier explains.** In 3 of them the values differ by about 2× the tolerance (~2e-6 relative). The other 3 are different operating points that the residual test could not referee.
* **4 runs where spark failed to converge** while ngspice succeeded, and **1 where ngspice failed** where spark succeeded.
* **26 circuits defeated both simulators.** These are usually junctions forward-biased directly across ideal voltage sources, which have no finite solution.

On the bridge-rectifier deck with tight tolerances, ngspice stops with *"Timestep too small;
time = 0.00671615 … trouble with node b"*. spark finishes the run, and its waveform matches
ngspice's default-tolerance run to 1.5e-4 of the swing.

## Build and run

The simulator only needs Lua 5.4. The tests also need ngspice.

```sh
sudo apt install lua5.4 ngspice
lua5.4 spark.lua examples/diff_pair.cir                 # print tables
lua5.4 spark.lua examples/ring_oscillator.cir --svg ring.svg --quiet
lua5.4 spark.lua examples/sallen_key.cir --raw          # every vector at full precision
lua5.4 examples/gallery.lua > gallery.svg               # the picture above
tests/run_all.sh                                        # Jacobian, transient and fuzz checks
lua5.4 tests/fuzz.lua 250 7 nonlinear                   # count, seed, linear|nonlinear|mixed
```

Supported input:

* **Elements:** `R C L K V I E G F H D Q M X`
* **Analyses:** `.op`, `.dc` (nested sweeps), `.ac dec|oct|lin`, `.tran tstep tstop [tstart [tmax]] [uic]`
* **Other commands:** `.model`, `.subckt`/`.ends` (nested, flattened as `x1.node`), `.ic`, `.nodeset`, `.options`, `.print`/`.plot` with `v(a)`, `v(a,b)`, `i(vx)`, `vdb`, `vp`, `vm`, `vr`, `vi`
* **Source waveforms:** `DC`, `AC mag phase`, `PULSE`, `SIN`, `PWL`, `EXP`
* **Netlist syntax:** engineering suffixes (`4.7k`, `1meg`, `10uF`, `25mil`) and `+` continuation lines

## Sample output

```
$ lua5.4 spark.lua examples/diff_pair.cir
DC transfer curve  --  BJT differential pair: DC transfer curve
           vin           v(c1)           v(c2)
          -0.2          9.9952       0.0545236
          -0.1         9.77683        0.272687
         -0.05         8.66338         1.38525
             0         5.02369         5.02369
          0.05         1.38531         8.66335
           0.1        0.272753         9.77682
           0.2       0.0546235          9.9952

$ lua5.4 spark.lua examples/ce_amplifier.cir
Operating point  --  Common-emitter amplifier (2N3904-like)
  v(b)                           2.028015
  v(c)                            5.67255
  v(e)                           1.355634
  i(vcc)                     -0.001558436
AC analysis: 44.12 dB mid-band gain, -3 dB points near 70 Hz and 700 kHz

$ lua5.4 spark.lua examples/ring_oscillator.cir | tail -3
  (304 timepoints accepted, 0 rejected by LTE, 0 Newton failures, 1226 iterations)
7 unknowns, 12 devices, 0.091 s
```

## How it works

* **`spark/parser.lua`**
  * Reads the netlist into logical lines, then parses engineering numbers, models, analyses and source specifications.
  * Flattens subcircuits recursively, prefixing internal nodes and element names with the instance name, as ngspice does.
* **`spark/engine.lua`** builds the circuit with modified nodal analysis. The unknowns are node voltages plus one branch current for each voltage source, inductor, E source and H source.
  * **Newton-Raphson.** Every device stamps its own linearisation. A step counts as converged only when the SPICE `reltol`/`vntol`/`abstol` test passes *and* no device limited its voltages.
  * **Fallbacks when the operating point fails to converge**, in order:
    1. damped Newton;
    2. gmin stepping on the diagonal;
    3. "true" gmin stepping on every junction, both using ngspice's adaptive-factor scheme;
    4. **pseudo-transient continuation**, which puts a capacitor on every node and marches in pseudo-time to the steady state;
    5. source stepping.

    Pseudo-transient continuation solved circuits that defeated the other methods.
  * **DC sweeps** start each point from the previous solution, and bisect the step when a point fails.
  * **Transient analysis.**
    * **Integration:** trapezoidal, falling back to backward Euler at the start and after breakpoints. Charge-based companion models feed a four-deep state history.
    * **Timestep control:** ngspice's local-truncation-error estimator (`CKTterr`, divided differences of charge). Steps are rejected and halved when the error is too large, cut by 8× when Newton fails, and steps are equalised before a breakpoint.
    * **Breakpoints and initial conditions:** PULSE and PWL corners become breakpoints. `.ic` is enforced during the initial operating point with a 1e10 S tie.
  * **AC analysis** linearises at the operating point. Devices store their small-signal conductances and capacitances, and a complex LU solves each frequency.
  * **KCL residual check:** `Ckt:residual` measures how well a candidate solution satisfies the circuit equations. The fuzzer uses it to referee disagreements.
* **`spark/devices.lua`** holds the models.
  * **Diode:** SPICE3 junction with ngspice's reverse cubic, breakdown fitted to IBV, depletion and transit-time charge.
  * **BJT:** Gummel-Poon DC (Early voltages, high injection, leakage currents), base/collector/emitter resistances, depletion charges and TF/TR diffusion charge, including the cross-capacitance term.
  * **MOSFET:** Shichman-Hodges with body effect and channel-length modulation, source/drain reversal, bulk junction diodes and capacitances, overlap capacitances.
  * **Limiting:** `pnjlim`, `fetlim` and `limvds` are ports of ngspice's.

  Each model's Jacobian was checked against finite differences. That check found that ngspice's `gmbs = γ/(2·sarg)` is not the true slope of its own threshold under forward body bias. spark uses the exact slope by default, which gives the same DC solution, better Newton steps and the true small-signal derivative. `.options gmbscompat=1` reproduces ngspice's slope, and the fuzzer uses it.
* **`spark/num.lua`**
  * Dense LU with partial pivoting (real and complex), plus **iterative refinement**. SPICE matrices mix 1e-6 S resistors with 1e7 S capacitor companions. Without refinement, rounding noise in a floating bridge sat above `vntol`, and the transient analysis stalled. The size of the last refinement correction becomes a noise floor in the convergence test, so Newton is never asked for digits the solve cannot deliver.
  * Also SPICE number parsing.
* **`spark/plot.lua`** writes the SVG charts, with log-frequency axes, nice ticks and legends.

### Limitations

* Dense matrices: fine up to a few hundred unknowns.
* Level-1 MOSFETs without Meyer gate capacitance (`TOX` is rejected), and no temperature dependence.
* No noise, pole-zero or Fourier analyses, and no behavioural sources.
* About 0.3% of random nonlinear circuits that ngspice solves still fail to converge in spark.
* The fuzz figures above come from `tests/fuzz.lua` with seeds 1-6 (nonlinear, 250 circuits each) and seeds 201-202 (linear, 500 each).
