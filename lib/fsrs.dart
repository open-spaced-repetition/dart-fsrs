/// This module defines each of the classes used in the fsrs package.
///
/// Classes:
///   State: Enum representing the learning state of a Card object.
///   Rating: Enum representing the four possible ratings when reviewing a card.
///   Card: Represents a flashcard in the FSRS system.
///   ReviewLog: Represents the log entry of a Card that has been reviewed.
///   Scheduler: The FSRS spaced-repetition scheduler.
///
/// This package implements FSRS-7 (34 parameters, dual long-term/short-term
/// stability). The model math lives in `src/fsrs7_model.dart`, ported from
/// the reference implementation open-spaced-repetition/fsrs-rs.
library;

import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'src/fsrs7_model.dart';

export 'src/fsrs7_model.dart'
    show
        defaultParameters,
        lowerBoundsParameters,
        upperBoundsParameters,
        stabilityMin,
        stabilityMax,
        initialStabilityMax,
        minDifficulty,
        maxDifficulty;

const fuzzRanges = [
  {
    'start': 2.5,
    'end': 7.0,
    'factor': 0.15,
  },
  {
    'start': 7.0,
    'end': 20.0,
    'factor': 0.1,
  },
  {
    'start': 20.0,
    'end': double.infinity,
    'factor': 0.05,
  },
];

/// {@template fsrs.state}
/// Enum representing the learning state of a Card object.
/// {@endtemplate}
enum State {
  learning(1),
  review(2),
  relearning(3);

  /// {@macro fsrs.state}
  const State(this.value);

  /// {@macro fsrs.state}
  static State fromValue(int value) {
    switch (value) {
      case 1:
        return State.learning;
      case 2:
        return State.review;
      case 3:
        return State.relearning;
      default:
        throw ArgumentError('Invalid state value: $value');
    }
  }

  final int value;
}

/// {@template fsrs.rating}
/// Enum representing the four possible ratings when reviewing a card.
/// {@endtemplate}
enum Rating {
  again(1),
  hard(2),
  good(3),
  easy(4);

  /// {@macro fsrs.rating}
  const Rating(this.value);

  /// {@macro fsrs.rating}
  static Rating fromValue(int value) {
    switch (value) {
      case 1:
        return Rating.again;
      case 2:
        return Rating.hard;
      case 3:
        return Rating.good;
      case 4:
        return Rating.easy;
      default:
        throw ArgumentError('Invalid rating value: $value');
    }
  }

  final int value;
}

/// {@template fsrs.card}
/// Represents a flashcard in the FSRS system.
/// {@endtemplate}
class Card {
  /// The id of the card. Defaults to the epoch milliseconds of when the card was created.
  final int cardId;

  /// The card's current learning state.
  State state;

  /// The card's current learning or relearning step or null if the card is in the Review state.
  int? step;

  /// Core mathematical parameter used for future scheduling.
  ///
  /// In FSRS-7 this is the long-term stability (S_long).
  double? stability;

  /// Core mathematical parameter used for future scheduling.
  ///
  /// In FSRS-7 this is the short-term stability (S_short; called
  /// `stability_fast` in fsrs-rs). It is null for new cards and defaults to
  /// [stability] when a card serialized by an older (FSRS-6) version is read.
  double? stabilityShort;

  /// Core mathematical parameter used for future scheduling.
  double? difficulty;

  /// The date and time when the card is due next.
  DateTime due;

  /// The date and time of the card's last review.
  DateTime? lastReview;

  /// {@macro fsrs.card}
  Card({
    required this.cardId,
    this.state = State.learning,
    this.step,
    this.stability,
    this.stabilityShort,
    this.difficulty,
    DateTime? due,
    this.lastReview,
  }) : due = due ?? DateTime.now().toUtc() {
    if (state == State.learning && step == null) {
      step = 0;
    }
  }

  // The Python original constructor uses time.sleep which can't be used in
  // Dart's constructor.
  // This method is used to create a Card object matching the behavior of the
  // Python original constructor.
  /// {@macro fsrs.card}
  static Future<Card> create({
    State state = State.learning,
    int? step,
    double? stability,
    double? stabilityShort,
    double? difficulty,
    DateTime? due,
    DateTime? lastReview,
  }) async {
    // epoch milliseconds of when the card was created
    final cardId = DateTime.now().millisecondsSinceEpoch;

    // wait 1ms to prevent potential cardId collision on next Card creation
    await Future.delayed(const Duration(milliseconds: 1));

    return Card(
      cardId: cardId,
      state: state,
      step: step,
      stability: stability,
      stabilityShort: stabilityShort,
      difficulty: difficulty,
      due: due,
      lastReview: lastReview,
    );
  }

  @override
  String toString() {
    return 'Card('
        'cardId: $cardId, '
        'state: $state, '
        'step: $step, '
        'stability: $stability, '
        'stabilityShort: $stabilityShort, '
        'difficulty: $difficulty, '
        'due: $due, '
        'lastReview: $lastReview)';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Card &&
        other.cardId == cardId &&
        other.state == state &&
        other.step == step &&
        other.stability == stability &&
        other.stabilityShort == stabilityShort &&
        other.difficulty == difficulty &&
        other.due == due &&
        other.lastReview == lastReview;
  }

  @override
  int get hashCode {
    return Object.hash(cardId, state, step, stability, stabilityShort,
        difficulty, due, lastReview);
  }

  /// Returns a JSON-serializable Map representation of the Card object.
  ///
  /// This method is specifically useful for storing Card objects in a database.
  Map<String, dynamic> toMap() {
    return {
      'cardId': cardId,
      'state': state.value,
      'step': step,
      'stability': stability,
      'stabilityShort': stabilityShort,
      'difficulty': difficulty,
      'due': due.toIso8601String(),
      'lastReview': lastReview?.toIso8601String(),
    };
  }

  /// {@macro fsrs.card}
  ///
  /// Creates a Card object from an existing Map.
  ///
  /// Maps written by older (FSRS-6) versions have no 'stabilityShort' key;
  /// the field stays null and is treated as equal to [stability] by the
  /// scheduler.
  static Card fromMap(Map<String, dynamic> sourceMap) {
    return Card(
      cardId: sourceMap['cardId'] as int,
      state: State.fromValue(sourceMap['state'] as int),
      step: sourceMap['step'] as int?,
      stability: sourceMap['stability'] as double?,
      stabilityShort: sourceMap['stabilityShort'] as double?,
      difficulty: sourceMap['difficulty'] as double?,
      due: DateTime.parse(sourceMap['due'] as String),
      lastReview: sourceMap['lastReview'] != null
          ? DateTime.parse(sourceMap['lastReview'] as String)
          : null,
    );
  }

  /// {@macro fsrs.card}
  ///
  /// Creates a copy of this Card with the given fields replaced with new values.
  Card copyWith({
    int? cardId,
    State? state,
    int? step,
    double? stability,
    double? stabilityShort,
    double? difficulty,
    DateTime? due,
    DateTime? lastReview,
  }) {
    return Card(
      cardId: cardId ?? this.cardId,
      state: state ?? this.state,
      step: step ?? this.step,
      stability: stability ?? this.stability,
      stabilityShort: stabilityShort ?? this.stabilityShort,
      difficulty: difficulty ?? this.difficulty,
      due: due ?? this.due,
      lastReview: lastReview ?? this.lastReview,
    );
  }
}

/// {@template fsrs.review_log}
/// Represents the log entry of a Card object that has been reviewed.
/// {@endtemplate}
class ReviewLog {
  /// The id of the card being reviewed.
  final int cardId;

  /// The rating given to the card during the review.
  final Rating rating;

  /// The date and time of the review.
  final DateTime reviewDateTime;

  /// The number of milliseconds it took to review the card or null if unspecified.
  final int? reviewDuration;

  /// {@macro fsrs.review_log}
  const ReviewLog({
    required this.cardId,
    required this.rating,
    required this.reviewDateTime,
    this.reviewDuration,
  });

  @override
  String toString() {
    return 'ReviewLog('
        'cardId: $cardId, '
        'rating: $rating, '
        'reviewDateTime: $reviewDateTime, '
        'reviewDuration: $reviewDuration)';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReviewLog &&
        other.cardId == cardId &&
        other.rating == rating &&
        other.reviewDateTime == reviewDateTime &&
        other.reviewDuration == reviewDuration;
  }

  @override
  int get hashCode {
    return Object.hash(cardId, rating, reviewDateTime, reviewDuration);
  }

  /// Returns a JSON-serializable Map representation of the ReviewLog object.
  ///
  /// This method is specifically useful for storing ReviewLog objects in a database.
  Map<String, dynamic> toMap() {
    return {
      'cardId': cardId,
      'rating': rating.value,
      'reviewDateTime': reviewDateTime.toIso8601String(),
      'reviewDuration': reviewDuration,
    };
  }

  /// {@macro fsrs.review_log}
  ///
  /// Creates a ReviewLog object from an existing Map.
  static ReviewLog fromMap(Map<String, dynamic> sourceMap) {
    return ReviewLog(
      cardId: sourceMap['cardId'] as int,
      rating: Rating.fromValue(sourceMap['rating'] as int),
      reviewDateTime: DateTime.parse(sourceMap['reviewDateTime'] as String),
      reviewDuration: sourceMap['reviewDuration'] as int?,
    );
  }
}

/// {@template fsrs.scheduler}
/// The FSRS scheduler.
///
/// Enables the reviewing and future scheduling of cards according to the FSRS algorithm.
/// {@endtemplate}
class Scheduler {
  /// The model weights of the FSRS scheduler.
  final List<double> parameters;

  /// The desired retention rate of cards scheduled with the scheduler.
  final double desiredRetention;

  /// Small time intervals that schedule cards in the Learning state.
  final List<Duration> learningSteps;

  /// Small time intervals that schedule cards in the Relearning state.
  final List<Duration> relearningSteps;

  /// The maximum number of days a Review-state card can be scheduled into the future.
  final int maximumInterval;

  /// Whether to apply a small amount of random 'fuzz' to calculated intervals.
  final bool enableFuzzing;

  late final Fsrs7Model _model;

  late math.Random _fuzzRandom;

  /// {@macro fsrs.scheduler}
  Scheduler({
    List<double> parameters = defaultParameters,
    this.desiredRetention = 0.9,
    this.learningSteps = const [
      Duration(minutes: 1),
      Duration(minutes: 10),
    ],
    this.relearningSteps = const [
      Duration(minutes: 10),
    ],
    this.maximumInterval = 36500,
    this.enableFuzzing = true,
  }) : parameters = List<double>.from(parameters) {
    _model = Fsrs7Model(this.parameters);
    _fuzzRandom = math.Random();
  }

  /// {@macro fsrs.scheduler}
  ///
  /// Creates a Scheduler with custom random number generator.
  ///
  /// This is useful for testing purposes, where you want to control the randomness of the scheduler.
  @visibleForTesting
  factory Scheduler.customRandom(
    math.Random random, {
    List<double> parameters = defaultParameters,
    double desiredRetention = 0.9,
    List<Duration> learningSteps = const [
      Duration(minutes: 1),
      Duration(minutes: 10),
    ],
    List<Duration> relearningSteps = const [
      Duration(minutes: 10),
    ],
    int maximumInterval = 36500,
    bool enableFuzzing = true,
  }) {
    final scheduler = Scheduler(
      parameters: parameters,
      desiredRetention: desiredRetention,
      learningSteps: learningSteps,
      relearningSteps: relearningSteps,
      maximumInterval: maximumInterval,
      enableFuzzing: enableFuzzing,
    );

    scheduler._fuzzRandom = random;

    return scheduler;
  }

  /// Fractional days between two datetimes, never negative. FSRS-7 is
  /// designed for fractional interval lengths, so same-day reviews are
  /// modeled through the same forgetting curve instead of a separate
  /// short-term formula.
  static double _elapsedDays(DateTime start, DateTime end) {
    return math.max(0.0,
        end.difference(start).inMicroseconds / Duration.microsecondsPerDay);
  }

  /// The card's effective short-term stability: [Card.stabilityShort], or
  /// [Card.stability] for cards serialized by older (FSRS-6) versions.
  static double _effectiveStabilityShort(Card card) =>
      card.stabilityShort ?? card.stability!;

  @override
  String toString() {
    return 'Scheduler('
        'parameters: $parameters, '
        'desiredRetention: $desiredRetention, '
        'learningSteps: $learningSteps, '
        'relearningSteps: $relearningSteps, '
        'maximumInterval: $maximumInterval, '
        'enableFuzzing: $enableFuzzing)';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Scheduler &&
        _listEquals(other.parameters, parameters) &&
        other.desiredRetention == desiredRetention &&
        _listEquals(other.learningSteps, learningSteps) &&
        _listEquals(other.relearningSteps, relearningSteps) &&
        other.maximumInterval == maximumInterval &&
        other.enableFuzzing == enableFuzzing;
  }

  @override
  int get hashCode {
    return Object.hash(
      Object.hashAll(parameters),
      desiredRetention,
      Object.hashAll(learningSteps),
      Object.hashAll(relearningSteps),
      maximumInterval,
      enableFuzzing,
    );
  }

  /// Calculates a Card object's current retrievability for a given date and time.
  ///
  /// The retrievability of a card is the predicted probability that the card is correctly recalled at the provided datetime.
  ///
  /// In FSRS-7 this is the weighted combination of the long-term and
  /// short-term forgetting curves, evaluated at the fractional number of days
  /// since the card's last review.
  ///
  /// Args:
  ///   - card: The card whose retrievability is to be calculated
  ///   - currentDateTime: The current date and time
  ///
  /// Returns:
  ///   - The retrievability of the Card object.
  double getCardRetrievability(Card card, {DateTime? currentDateTime}) {
    if (card.lastReview == null ||
        card.stability == null ||
        card.difficulty == null) {
      return 0;
    }

    currentDateTime ??= DateTime.now().toUtc();
    final elapsedDays = _elapsedDays(card.lastReview!, currentDateTime);

    return _model.forgettingCurve(
      elapsedDays,
      card.stability!,
      _effectiveStabilityShort(card),
      card.difficulty!,
    );
  }

  /// Reviews a card with a given rating at a given time for a specified duration.
  ///
  /// Args:
  ///   - [card]: The card being reviewed.
  ///   - [rating]: The chosen rating for the card being reviewed.
  ///   - [reviewDateTime]: The date and time of the review.
  ///   - [reviewDuration]: The number of milliseconds it took to review the card or null if unspecified.
  ///
  /// Returns:
  ///   - A tuple containing the updated, reviewed card and its corresponding review log.
  ///
  /// Throws:
  ///   - ArgumentError: If the [reviewDateTime] argument is not in UTC.
  ({Card card, ReviewLog reviewLog}) reviewCard(
    Card card,
    Rating rating, {
    DateTime? reviewDateTime,
    int? reviewDuration,
  }) {
    if (reviewDateTime != null && !reviewDateTime.isUtc) {
      throw ArgumentError('datetime must be in UTC');
    }

    card = card.copyWith();

    reviewDateTime ??= DateTime.now().toUtc();

    Duration nextInterval;

    switch (card.state) {
      case State.learning:
        _updateMemoryState(card, rating, reviewDateTime);

        // calculate the card's next interval
        // first if-clause handles edge case where the Card in the Learning state was previously
        // scheduled with a Scheduler with more learningSteps than the current Scheduler
        if (learningSteps.isEmpty ||
            (card.step! >= learningSteps.length &&
                [Rating.hard, Rating.good, Rating.easy].contains(rating))) {
          card.state = State.review;
          card.step = null;

          nextInterval = Duration(days: _nextIntervalDays(card));
        } else {
          switch (rating) {
            case Rating.again:
              card.step = 0;
              nextInterval = learningSteps[card.step!];

            case Rating.hard:
              // card step stays the same

              if (card.step == 0 && learningSteps.length == 1) {
                nextInterval = learningSteps[0] * 1.5;
              } else if (card.step == 0 && learningSteps.length >= 2) {
                nextInterval = (learningSteps[0] + learningSteps[1]) ~/ 2;
              } else {
                nextInterval = learningSteps[card.step!];
              }

            case Rating.good:
              if (card.step! + 1 == learningSteps.length) {
                // the last step
                card.state = State.review;
                card.step = null;

                nextInterval = Duration(days: _nextIntervalDays(card));
              } else {
                card.step = card.step! + 1;
                nextInterval = learningSteps[card.step!];
              }
              break;

            case Rating.easy:
              card.state = State.review;
              card.step = null;

              nextInterval = Duration(days: _nextIntervalDays(card));
              break;
          }
        }
        break;

      case State.review:
        _updateMemoryState(card, rating, reviewDateTime);

        // calculate the card's next interval
        switch (rating) {
          case Rating.again:
            // if there are no relearning steps (they were left blank)
            if (relearningSteps.isEmpty) {
              nextInterval = Duration(days: _nextIntervalDays(card));
            } else {
              card.state = State.relearning;
              card.step = 0;
              nextInterval = relearningSteps[card.step!];
            }

          case Rating.hard || Rating.good || Rating.easy:
            nextInterval = Duration(days: _nextIntervalDays(card));
        }

      case State.relearning:
        _updateMemoryState(card, rating, reviewDateTime);

        // calculate the card's next interval
        // first if-clause handles edge case where the Card in the Relearning state was previously
        // scheduled with a Scheduler with more relearningSteps than the current Scheduler
        if (relearningSteps.isEmpty ||
            (card.step! >= relearningSteps.length &&
                [Rating.hard, Rating.good, Rating.easy].contains(rating))) {
          card.state = State.review;
          card.step = null;

          nextInterval = Duration(days: _nextIntervalDays(card));
        } else {
          switch (rating) {
            case Rating.again:
              card.step = 0;
              nextInterval = relearningSteps[card.step!];

            case Rating.hard:
              // card step stays the same

              if (card.step == 0 && relearningSteps.length == 1) {
                nextInterval = relearningSteps[0] * 1.5;
              } else if (card.step == 0 && relearningSteps.length >= 2) {
                nextInterval = (relearningSteps[0] + relearningSteps[1]) ~/ 2;
              } else {
                nextInterval = relearningSteps[card.step!];
              }

            case Rating.good:
              if (card.step! + 1 == relearningSteps.length) {
                // the last step
                card.state = State.review;
                card.step = null;

                nextInterval = Duration(days: _nextIntervalDays(card));
              } else {
                card.step = card.step! + 1;
                nextInterval = relearningSteps[card.step!];
              }

            case Rating.easy:
              card.state = State.review;
              card.step = null;

              nextInterval = Duration(days: _nextIntervalDays(card));
          }
        }
    }

    if (enableFuzzing && card.state == State.review) {
      nextInterval = _getFuzzedInterval(nextInterval);
    }

    card.due = reviewDateTime.add(nextInterval);
    card.lastReview = reviewDateTime;

    final reviewLog = ReviewLog(
      cardId: card.cardId,
      rating: rating,
      reviewDateTime: reviewDateTime,
      reviewDuration: reviewDuration,
    );

    return (card: card, reviewLog: reviewLog);
  }

  /// Returns a JSON-serializable Map representation of the Scheduler object.
  ///
  /// This method is specifically useful for storing Scheduler objects in a database.
  Map<String, dynamic> toMap() {
    return {
      'parameters': parameters,
      'desiredRetention': desiredRetention,
      'learningSteps': learningSteps.map((step) => step.inSeconds).toList(),
      'relearningSteps': relearningSteps.map((step) => step.inSeconds).toList(),
      'maximumInterval': maximumInterval,
      'enableFuzzing': enableFuzzing,
    };
  }

  /// {@macro fsrs.scheduler}
  ///
  /// Creates a Scheduler object from an existing Map.
  static Scheduler fromMap(Map<String, dynamic> sourceMap) {
    return Scheduler(
      parameters: List<double>.from(sourceMap['parameters']),
      desiredRetention: sourceMap['desiredRetention'] as double,
      learningSteps: (sourceMap['learningSteps'] as List)
          .map((step) => Duration(seconds: step as int))
          .toList(),
      relearningSteps: (sourceMap['relearningSteps'] as List)
          .map((step) => Duration(seconds: step as int))
          .toList(),
      maximumInterval: sourceMap['maximumInterval'] as int,
      enableFuzzing: sourceMap['enableFuzzing'] as bool,
    );
  }

  /// Updates the card's memory state (S_long, S_short, D) for a review.
  ///
  /// The first review initializes the state from the rating; every later
  /// review runs the unified FSRS-7 update at the fractional number of days
  /// since the last review (same-day reviews included — FSRS-7 has no
  /// separate short-term formula).
  void _updateMemoryState(Card card, Rating rating, DateTime reviewDateTime) {
    if (card.stability == null || card.difficulty == null) {
      final initial = _model.initialMemoryState(rating.value);
      card.stability = initial.stability;
      card.stabilityShort = initial.stabilityShort;
      card.difficulty = initial.difficulty;
      return;
    }

    final elapsedDays = card.lastReview != null
        ? _elapsedDays(card.lastReview!, reviewDateTime)
        : 0.0;
    final next = _model.nextMemoryState(
      stability: card.stability!,
      stabilityShort: _effectiveStabilityShort(card),
      difficulty: card.difficulty!,
      elapsedDays: elapsedDays,
      rating: rating.value,
    );
    card.stability = next.stability;
    card.stabilityShort = next.stabilityShort;
    card.difficulty = next.difficulty;
  }

  /// The card's next interval in whole days: the FSRS-7 iterative interval
  /// solver's output, rounded, at least 1 day and at most [maximumInterval].
  int _nextIntervalDays(Card card) {
    final rawInterval = _model.nextInterval(
      card.stability!,
      _effectiveStabilityShort(card),
      card.difficulty!,
      desiredRetention,
    );

    var days = rawInterval.round(); // intervals are full days

    // must be at least 1 day long
    days = math.max(days, 1);

    // can not be longer than the maximum interval
    days = math.min(days, maximumInterval);

    return days;
  }

  /// Takes the current calculated interval and adds a small amount of random fuzz to it.
  /// For example, a card that would've been due in 50 days, after fuzzing, might be due in 49, or 51 days.
  ///
  /// Args:
  ///   - interval: The calculated next interval, before fuzzing.
  ///
  /// Returns:
  ///   - The new interval, after fuzzing.
  Duration _getFuzzedInterval(Duration interval) {
    final intervalDays = interval.inDays;

    // fuzz is not applied to intervals less than 2.5
    if (intervalDays < 2.5) {
      return interval;
    }

    /// Helper function that computes the possible upper and lower bounds of the interval after fuzzing.
    (int minIvL, int maxIvL) getFuzzRange(int intervalDays) {
      var delta = 1.0;
      for (final fuzzRange in fuzzRanges) {
        delta += fuzzRange['factor']! *
            math.max(
              math.min(intervalDays, fuzzRange['end']!) - fuzzRange['start']!,
              0.0,
            );
      }

      var minIvL = (intervalDays - delta).round().toInt();
      var maxIvL = (intervalDays + delta).round().toInt();

      // make sure the minIvL and maxIvL fall into a valid range
      minIvL = math.max(2, minIvL);
      maxIvL = math.min(maxIvL, maximumInterval);
      minIvL = math.min(minIvL, maxIvL);

      return (minIvL, maxIvL);
    }

    final (minIvL, maxIvL) = getFuzzRange(intervalDays);

    num fuzzedIntervalDays = (_fuzzRandom.nextDouble() *
            (maxIvL - minIvL + 1)) +
        minIvL; // the next interval is a random value between minIvL and maxIvL

    fuzzedIntervalDays = math.min(fuzzedIntervalDays.round(), maximumInterval);

    final fuzzedInterval = Duration(days: fuzzedIntervalDays.toInt());

    return fuzzedInterval;
  }
}

// Dart's Utils section
// This section contains utility functions that are not part of the main
// repository

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
