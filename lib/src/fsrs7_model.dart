/// FSRS-7 model math.
///
/// Ported from the FSRS-7 reference implementation
/// (open-spaced-repetition/fsrs-rs, `src/model_v7.rs`) and the specification
/// in the awesome-fsrs wiki ("The Algorithm" → "FSRS-7").
///
/// FSRS-7 represents memory stability with two values: long-term stability
/// (S_long) and short-term stability (S_short, called `stability_fast` in
/// fsrs-rs), plus difficulty (D). Retrievability is a weighted combination of
/// two power-law forgetting curves, one per stability value, so intervals can
/// no longer be solved analytically and are found iteratively.
///
/// This library is internal: the public API lives in `package:fsrs/fsrs.dart`.
library;

import 'dart:math' as math;

/// The 34 default FSRS-7 model weights (w0..w33).
///
/// Source: fsrs-rs `DEFAULT_PARAMETERS` / srs-benchmark `fsrs_v7.py` `init_w`.
const defaultParameters = [
  0.1104,
  2.2395,
  3.9221,
  11.7841,
  6.1686,
  0.6457,
  3.6807,
  1.9795,
  0.0,
  1.3826,
  0.7024,
  0.5999,
  0.8146,
  0.6398,
  1.0,
  1.3207,
  0.6707,
  3.8668,
  0.4416,
  0.0934,
  1.8631,
  0.6162,
  1.0869,
  0.1567,
  0.0801,
  0.2421,
  0.9464,
  0.1433,
  0.7145,
  0.0,
  0.5667,
  0.3734,
  0.5333,
  0.3048,
];

/// The minimum allowed value for a stability (S_long or S_short).
const stabilityMin = 0.0001;

/// The maximum allowed value for a stability (S_long or S_short).
const stabilityMax = 36500.0;

/// The maximum initial stability (w0..w3 upper bound base).
const initialStabilityMax = 100.0;

/// The minimum allowed difficulty.
const minDifficulty = 1.0;

/// The maximum allowed difficulty.
const maxDifficulty = 10.0;

/// Lower bounds for the 34 FSRS-7 parameters, from fsrs-rs
/// `parameter_clipper_v7.rs`. fsrs-rs clips out-of-range values; this package
/// throws instead (see [validateParameters]).
///
/// Additional ordering constraints not expressible per-index:
/// w1 >= w0, w2 >= w1, w3 >= w2 (initial stabilities ordered
/// Again <= Hard <= Good <= Easy) and w26 >= w25.
const lowerBoundsParameters = [
  stabilityMin, // w0
  stabilityMin, // w1 (additionally >= w0)
  stabilityMin, // w2 (additionally >= w1)
  stabilityMin, // w3 (additionally >= w2)
  1.0, // w4
  0.001, // w5
  0.1, // w6
  0.0, // w7
  0.0, // w8
  0.3, // w9
  0.01, // w10
  0.1, // w11
  0.0, // w12
  0.0, // w13
  1.0, // w14
  0.0, // w15
  0.0, // w16
  0.5, // w17
  0.001, // w18
  0.001, // w19
  0.0, // w20
  0.0, // w21
  1.0, // w22
  0.01, // w23
  0.01, // w24
  0.2, // w25
  0.5, // w26 (additionally >= w25)
  0.01, // w27
  0.1, // w28
  0.0, // w29
  0.1, // w30
  0.0, // w31
  0.0, // w32
  0.0, // w33
];

/// Upper bounds for the 34 FSRS-7 parameters, from fsrs-rs
/// `parameter_clipper_v7.rs`.
const upperBoundsParameters = [
  initialStabilityMax / 2, // w0
  initialStabilityMax, // w1
  initialStabilityMax, // w2
  initialStabilityMax, // w3
  10.0, // w4
  4.0, // w5
  4.0, // w6
  4.0, // w7
  1.2, // w8
  3.0, // w9
  1.5, // w10
  1.0, // w11
  3.5, // w12
  1.0, // w13
  7.0, // w14
  4.0, // w15
  2.0, // w16
  6.0, // w17
  1.5, // w18
  1.0, // w19
  5.0, // w20
  1.0, // w21
  7.0, // w22
  0.25, // w23
  0.95, // w24
  0.85, // w25
  0.99, // w26
  1.0, // w27
  1.0, // w28
  0.9, // w29
  1.1, // w30
  1.0, // w31
  0.6, // w32
  0.6, // w33
];

/// Validates a list of 34 FSRS-7 parameters.
///
/// Throws [ArgumentError] if the length is wrong, any value is out of its
/// bounds (which also catches NaN and infinity), the initial stabilities are
/// not ordered Again <= Hard <= Good <= Easy, or w26 < w25.
void validateParameters(List<double> parameters) {
  if (parameters.length != lowerBoundsParameters.length) {
    throw ArgumentError('Expected ${lowerBoundsParameters.length} parameters, '
        'got ${parameters.length}.');
  }

  final errorMessages = <String>[];
  for (var i = 0; i < parameters.length; i++) {
    final parameter = parameters[i];
    final lowerBound = lowerBoundsParameters[i];
    final upperBound = upperBoundsParameters[i];

    if (!(lowerBound <= parameter && parameter <= upperBound)) {
      errorMessages.add('parameters[$i] = $parameter is out of bounds: '
          '($lowerBound, $upperBound)');
    }
  }

  // Initial stabilities must be ordered Again <= Hard <= Good <= Easy.
  for (var i = 1; i < 4; i++) {
    if (parameters[i] < parameters[i - 1]) {
      errorMessages.add('parameters[$i] = ${parameters[i]} must be >= '
          'parameters[${i - 1}] = ${parameters[i - 1]} '
          '(initial stabilities must be ordered Again <= Hard <= Good <= Easy)');
    }
  }

  // Forgetting-curve factor ordering (fsrs-rs parameter_clipper_v7).
  if (parameters[26] < parameters[25]) {
    errorMessages.add('parameters[26] = ${parameters[26]} must be >= '
        'parameters[25] = ${parameters[25]}');
  }

  if (errorMessages.isNotEmpty) {
    throw ArgumentError('One or more parameters are out of bounds:\n'
        '${errorMessages.join('\n')}');
  }
}

/// The smallest time interval the FSRS-7 interval solver works with (1 second
/// expressed in days), matching fsrs-rs `MIN_T`.
const _minT = 1.0 / 86400.0;

/// Newton iterations in the FSRS-7 interval solver (fsrs-rs
/// `INTERVAL_NEWTON_ITERS`).
const _newtonIters = 7;

/// Bisection iterations in the FSRS-7 interval solver fallback (fsrs-rs
/// `BISECTION_ITERS`).
const _bisectionIters = 50;

/// The FSRS-7 model: pure math over a fixed set of 34 parameters.
///
/// All elapsed times are in (possibly fractional) days. Ratings are ints in
/// 1..4 (1 = Again, 2 = Hard, 3 = Good, 4 = Easy) and are clamped into that
/// range, matching fsrs-rs.
class Fsrs7Model {
  /// The model weights (w0..w33). Copied defensively on construction.
  final List<double> parameters;

  /// Creates a model from 34 parameters, validating them first.
  Fsrs7Model(List<double> parameters)
      : parameters = List<double>.unmodifiable(parameters) {
    validateParameters(this.parameters);
  }

  /// Clamps a stability into [stabilityMin, stabilityMax].
  double clampStability(double stability) =>
      stability.clamp(stabilityMin, stabilityMax).toDouble();

  /// Clamps a difficulty into [minDifficulty, maxDifficulty].
  double clampDifficulty(double difficulty) =>
      difficulty.clamp(minDifficulty, maxDifficulty).toDouble();

  /// The unclamped initial long-term stability for a rating: w[rating - 1].
  double initialStabilityRaw(int rating) => parameters[rating.clamp(1, 4) - 1];

  /// The initial long-term stability for a rating, clamped to
  /// [stabilityMin, stabilityMax].
  double initialStability(int rating) =>
      clampStability(initialStabilityRaw(rating));

  /// The unclamped initial difficulty for a rating:
  /// w4 - e^(w5 * (rating - 1)) + 1.
  ///
  /// Note: like fsrs-rs, this is NOT clamped; the mean-reversion term of the
  /// difficulty update uses the raw value.
  double initialDifficultyRaw(int rating) {
    final g = rating.clamp(1, 4);
    return parameters[4] - math.exp(parameters[5] * (g - 1)) + 1;
  }

  /// The initial difficulty for a rating, clamped to [minDifficulty,
  /// maxDifficulty].
  double initialDifficulty(int rating) =>
      clampDifficulty(initialDifficultyRaw(rating));

  /// The memory state after a card's first review.
  ///
  /// S_long = w[rating - 1], S_short = 0.8 * S_long, D = D_init(rating).
  ({double stability, double stabilityShort, double difficulty})
      initialMemoryState(int rating) {
    final stability = initialStability(rating);
    return (
      stability: stability,
      stabilityShort: clampStability(stability * 0.8),
      difficulty: initialDifficulty(rating),
    );
  }

  /// The short-term component of the FSRS-7 forgetting curve, R_short(t).
  ///
  /// d_short = w23 * S_short^(w33 - 0.3) (magnitude clamped to 0.01..0.95),
  /// f_short = w25^(-1/d_short) - 1 (with fsrs-rs's exp cap at 60),
  /// R_short = (1 + f_short * t / S_short)^(-d_short).
  ///
  /// Unlike the combined curve, this has no difficulty dependence and no
  /// output affine transform (matches fsrs-rs `fast_component_recall_scalar`).
  double shortTermRecall(double t, double stabilityShort) {
    final t0 = math.max(0.0, t);
    final sFast = clampStability(stabilityShort);
    final decay1Mag = (parameters[23] * math.pow(sFast, parameters[33] - 0.3))
        .clamp(0.01, 0.95)
        .toDouble();
    final decay1 = -decay1Mag;
    final factor1 =
        math.exp(math.min(math.log(parameters[25]) / decay1, 60.0)) - 1.0;
    return math.pow(1.0 + factor1 * (t0 / sFast), decay1).toDouble();
  }

  /// The combined FSRS-7 forgetting curve R(t) for a memory state.
  ///
  /// R is the weighted average of the short-term curve R_short (over
  /// S_short) and the long-term curve R_long (over S_long, with a
  /// difficulty-dependent time scale), with state-dependent weights:
  ///
  /// W_short = w27 * S_short^(-w29),
  /// W_long = w28 * S_long^w30 * e^((w31 - 0.5) * (D - 5)).
  ///
  /// Following fsrs-rs, the result is mapped by R * (1 - 2e-5) + 1e-5 so it
  /// stays strictly inside (0, 1).
  double forgettingCurve(
    double t,
    double stability,
    double stabilityShort,
    double difficulty,
  ) {
    final t0 = math.max(0.0, t);
    final s = clampStability(stability);
    final sFast = clampStability(stabilityShort);
    final d = clampDifficulty(difficulty);

    final r1 = shortTermRecall(t0, sFast);

    final decay2 = -parameters[24].clamp(0.01, 0.95).toDouble();
    final factor2 = math.pow(parameters[26], 1.0 / decay2).toDouble() - 1.0;
    final dTimescale = math.exp((d - 5.0) * (parameters[32] - 0.3));
    final r2 =
        math.pow(1.0 + factor2 * dTimescale * (t0 / s), decay2).toDouble();

    final weight1 =
        parameters[27] * math.pow(sFast, -parameters[29]).toDouble();
    final weight2 = parameters[28] *
        math.pow(s, parameters[30]).toDouble() *
        math.exp((d - 5.0) * (parameters[31] - 0.5));
    final retention = (weight1 * r1 + weight2 * r2) / (weight1 + weight2);
    return retention * (1.0 - 2e-5) + 1e-5;
  }

  /// The combined forgetting curve and its derivative dR/dt, used by the
  /// interval solver's Newton iterations (fsrs-rs
  /// `fsrs7_forgetting_curve_and_derivative_scalar`).
  (double retention, double derivative) forgettingCurveAndDerivative(
    double t,
    double stability,
    double stabilityShort,
    double difficulty,
  ) {
    final t0 = math.max(0.0, t);
    final s = clampStability(stability);
    final sFast = clampStability(stabilityShort);
    final d = clampDifficulty(difficulty);

    final decay1Mag = (parameters[23] * math.pow(sFast, parameters[33] - 0.3))
        .clamp(0.01, 0.95)
        .toDouble();
    final decay1 = -decay1Mag;
    final factor1 =
        math.exp(math.min(math.log(parameters[25]) / decay1, 60.0)) - 1.0;
    final b1 = 1.0 + factor1 * (t0 / sFast);
    final r1 = math.pow(b1, decay1).toDouble();
    final dr1dt =
        decay1 * math.pow(b1, decay1 - 1.0).toDouble() * factor1 / sFast;

    final decay2 = -parameters[24].clamp(0.01, 0.95).toDouble();
    final factor2 = math.pow(parameters[26], 1.0 / decay2).toDouble() - 1.0;
    final dTimescale = math.exp((d - 5.0) * (parameters[32] - 0.3));
    final b2 = 1.0 + factor2 * dTimescale * (t0 / s);
    final r2 = math.pow(b2, decay2).toDouble();
    final dr2dt = decay2 *
        math.pow(b2, decay2 - 1.0).toDouble() *
        factor2 *
        dTimescale /
        s;

    final weight1 =
        parameters[27] * math.pow(sFast, -parameters[29]).toDouble();
    final weight2 = parameters[28] *
        math.pow(s, parameters[30]).toDouble() *
        math.exp((d - 5.0) * (parameters[31] - 0.5));
    final weightSum = math.max(weight1 + weight2, 1e-9);
    final retention = (weight1 * r1 + weight2 * r2) / weightSum;
    final derivative = (weight1 * dr1dt + weight2 * dr2dt) / weightSum;
    return (
      retention * (1.0 - 2e-5) + 1e-5,
      derivative * (1.0 - 2e-5),
    );
  }

  /// The FSRS-7 stability update for one stability value.
  ///
  /// `start` selects the parameter block: 7 for S_long (updated with the
  /// combined retrievability R) and 15 for S_short (updated with R_short).
  ///
  /// On success (rating > 1): S' = S * (1 + e^(w_start - 1.5) * (11 - D) *
  /// S^(-w_start+1) * (e^((1 - R) * w_start+2) - 1) * H * E), where H is the
  /// hard penalty w_start+6 (rating 2) and E the easy bonus w_start+7
  /// (rating 4); the result is floored at the post-lapse stability.
  ///
  /// On lapse (rating 1): S' = min(S, w_start+3 * ((S + 1)^w_start+4 - 1) *
  /// e^((1 - R) * w_start+5)) — no difficulty term in FSRS-7.
  double stabilityForSet(
    double lastStability,
    double lastDifficulty,
    double retrievability,
    int rating,
    int start,
  ) {
    final g = rating.clamp(1, 4);
    final hardPenalty = g == 2 ? parameters[start + 6] : 1.0;
    final easyBonus = g == 4 ? parameters[start + 7] : 1.0;
    final newStabilityFail = parameters[start + 3] *
        (math.pow(lastStability + 1.0, parameters[start + 4]).toDouble() -
            1.0) *
        math.exp((1.0 - retrievability) * parameters[start + 5]);
    final postLapseStability = math.min(lastStability, newStabilityFail);
    final stabilityIncrease = math.exp(parameters[start] - 1.5) *
            (11.0 - lastDifficulty) *
            math.pow(lastStability, -parameters[start + 1]).toDouble() *
            (math.exp((1.0 - retrievability) * parameters[start + 2]) - 1.0) *
            hardPenalty *
            easyBonus +
        1.0;
    final newStabilitySuccess =
        math.max(postLapseStability, lastStability * stabilityIncrease);
    final result = g > 1 ? newStabilitySuccess : postLapseStability;
    return clampStability(result);
  }

  /// The difficulty update for a review after the first.
  ///
  /// delta_D = -w6 * (rating - 3) * (10 - D) / 9 * L, where L = R + 0.1 on a
  /// lapse (rating 1) and 1 otherwise; then D' = clamp(0.01 * D_init(4) +
  /// 0.99 * (D + delta_D), 1, 10) with the raw (unclamped) D_init(4).
  double nextDifficulty(
    double difficulty,
    int rating,
    double retrievability,
  ) {
    final g = rating.clamp(1, 4);
    var deltaD = -parameters[6] * (g - 3.0);
    if (g == 1) {
      deltaD *= retrievability + 0.1;
    }
    final damped = difficulty + (10.0 - difficulty) * deltaD / 9.0;
    final meanReverted = initialDifficultyRaw(4) * 0.01 + damped * 0.99;
    return clampDifficulty(meanReverted);
  }

  /// The memory state after a review of a card that already has a state.
  ///
  /// Both stability values are updated with [stabilityForSet] — S_long with
  /// the combined retrievability R (parameter block starting at w7), S_short
  /// with R_short (block starting at w15). After a lapse, S_short is
  /// additionally capped at 0.8 * S_long.
  ({double stability, double stabilityShort, double difficulty})
      nextMemoryState({
    required double stability,
    required double stabilityShort,
    required double difficulty,
    required double elapsedDays,
    required int rating,
  }) {
    final s = clampStability(stability);
    final sFast = clampStability(stabilityShort);
    final d = clampDifficulty(difficulty);
    final dt = math.max(0.0, elapsedDays);
    final g = rating.clamp(1, 4);

    final retrievability = forgettingCurve(dt, s, sFast, d);
    final newStability = stabilityForSet(s, d, retrievability, g, 7);
    final shortTermRetrievability = shortTermRecall(dt, sFast);
    var newStabilityShort =
        stabilityForSet(sFast, d, shortTermRetrievability, g, 15);
    if (g == 1) {
      newStabilityShort = math.min(newStabilityShort, newStability * 0.8);
    }
    final newDifficulty = nextDifficulty(d, g, retrievability);
    return (
      stability: newStability,
      stabilityShort: clampStability(newStabilityShort),
      difficulty: newDifficulty,
    );
  }

  /// The interval (in days, fractional) at which the forgetting curve of the
  /// given memory state falls to [desiredRetention].
  ///
  /// FSRS-7 has no closed-form inverse, so this solves iteratively: Newton
  /// iterations on log(t) using the curve derivative, falling back to
  /// bisection (fsrs-rs `fsrs7_next_interval_scalar_for_state`).
  double nextInterval(
    double stability,
    double stabilityShort,
    double difficulty,
    double desiredRetention,
  ) {
    final dr = desiredRetention.clamp(0.0001, 0.9999).toDouble();
    if (dr >= 0.9999) {
      return 0.0;
    }
    final s = clampStability(stability);
    final sFast = clampStability(stabilityShort);
    final d = clampDifficulty(difficulty);

    final minLogT = math.log(_minT);
    final maxLogT = math.log(stabilityMax);
    var logT = math.log(math.max(math.max(s, sFast), _minT));
    for (var i = 0; i < _newtonIters; i++) {
      logT = logT.clamp(minLogT, maxLogT).toDouble();
      final t = math.exp(logT).clamp(_minT, stabilityMax).toDouble();
      final (retrievability, derivative) =
          forgettingCurveAndDerivative(t, s, sFast, d);
      final dfDu = math.min(derivative * t, -1e-12);
      final step = ((retrievability - dr) / dfDu).clamp(-4.0, 4.0).toDouble();
      logT -= step;
      if (!logT.isFinite) {
        return _nextIntervalBisection(s, sFast, d, dr);
      }
    }
    final interval = math.exp(logT).clamp(0.0, stabilityMax).toDouble();
    final retrievability = forgettingCurve(interval, s, sFast, d);
    if (retrievability.isFinite && (retrievability - dr).abs() <= 1e-3) {
      return interval;
    }
    return _nextIntervalBisection(s, sFast, d, dr);
  }

  /// Bisection fallback for [nextInterval] (fsrs-rs
  /// `fsrs7_next_interval_bisection_scalar_for_state`).
  double _nextIntervalBisection(
    double s,
    double sFast,
    double d,
    double dr,
  ) {
    var low = 0.0;
    var high = math.max(math.max(s, sFast), 1.0);
    while (forgettingCurve(high, s, sFast, d) > dr && high < stabilityMax) {
      high = math.min(high * 2.0, stabilityMax);
    }
    for (var i = 0; i < _bisectionIters; i++) {
      final mid = (low + high) * 0.5;
      if (forgettingCurve(mid, s, sFast, d) > dr) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return ((low + high) * 0.5).clamp(0.0, stabilityMax).toDouble();
  }
}
