import 'package:fsrs/fsrs.dart';

void main() async {
  // note: the following arguments are also the defaults
  var scheduler = Scheduler(
    parameters: [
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
    ],
    desiredRetention: 0.9,
    learningSteps: [
      Duration(minutes: 1),
      Duration(minutes: 10),
    ],
    relearningSteps: [
      Duration(minutes: 10),
    ],
    maximumInterval: 36500,
    enableFuzzing: true,
  );

  final cardInitial = await Card.create();

  // Rating.Again (==1) forgot the card
  // Rating.Hard (==2) remembered the card with serious difficulty
  // Rating.Good (==3) remembered the card after a hesitation
  // Rating.Easy (==4) remembered the card easily

  final rating = Rating.again;

  final (:card, :reviewLog) = scheduler.reviewCard(cardInitial, rating);

  print("Card rated ${reviewLog.rating} at ${reviewLog.reviewDateTime}");

  final due = card.due;

  // how much time between when the card is due and now
  final timeDelta = due.difference(DateTime.now());

  print("Card due on $due");
  print("Card due in ${timeDelta.inSeconds} seconds");

  final retrievability = scheduler.getCardRetrievability(card);

  print("There is a $retrievability probability that this card is remembered.");

  // serialize before storage
  final schedulerDict = scheduler.toMap();
  final cardDict = card.toMap();
  final reviewLogDict = reviewLog.toMap();

  // deserialize from dict
  final newScheduler = Scheduler.fromMap(schedulerDict);
  final newCard = Card.fromMap(cardDict);
  final newReviewLog = ReviewLog.fromMap(reviewLogDict);

  print(
      "Are the original and deserialized schedulers equal? ${scheduler == newScheduler}");
  print("Are the original and deserialized cards equal? ${card == newCard}");
  print(
      "Are the original and deserialized review logs equal? ${reviewLog == newReviewLog}");
}
