part of 'mk_events.dart';

/// The Lambda integrations that [MkEvents] makes events for.
enum MkEventKind {
  /// API Gateway REST APIs, payload 1.0.
  apiGatewayV1,

  /// API Gateway HTTP APIs, payload 2.0.
  apiGatewayV2,

  /// Lambda Function URLs. The format is the format of payload 2.0.
  functionUrl,

  /// An Application Load Balancer with multi-value headers.
  alb,

  /// An Application Load Balancer without multi-value headers.
  albSingleValue,
}
