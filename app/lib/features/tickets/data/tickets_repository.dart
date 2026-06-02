import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../domain/ticket.dart';

/// Raised on a known, user-presentable tickets failure.
class TicketsException implements Exception {
  const TicketsException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'TicketsException($code): $message';
}

final ticketsRepositoryProvider = Provider<TicketsRepository>((ref) {
  return TicketsRepository(dio: ref.watch(dioProvider));
});

/// Optional list filters that map 1:1 to the BFF `GET /v1/tickets` query params.
class TicketFilters {
  const TicketFilters({
    this.status,
    this.category,
    this.priority,
    this.customerId,
    this.search,
    this.page,
    this.limit,
  });

  final String? status;
  final String? category;
  final String? priority;
  final String? customerId;
  final String? search;
  final int? page;
  final int? limit;

  Map<String, dynamic> toQuery() {
    final query = <String, dynamic>{};
    if (status != null) query['status'] = status;
    if (category != null) query['category'] = category;
    if (priority != null) query['priority'] = priority;
    if (customerId != null) query['customerId'] = customerId;
    if (search != null && search!.isNotEmpty) query['search'] = search;
    if (page != null) query['page'] = page;
    if (limit != null) query['limit'] = limit;
    return query;
  }
}

class TicketsRepository {
  TicketsRepository({required Dio dio}) : _dio = dio;

  final Dio _dio;

  /// `GET /v1/tickets` → returns the technician's assigned OTs.
  ///
  /// The BFF already scopes to the logged-in technician (`assignedTo`); the app
  /// just renders `items`.
  Future<List<Ticket>> getTickets({TicketFilters? filters}) async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        '/tickets',
        queryParameters: filters?.toQuery(),
      );

      final status = resp.statusCode ?? 0;
      if (status != 200 || resp.data == null) {
        throw _mapError(status, resp.data);
      }

      final items = resp.data!['items'];
      if (items is! List) {
        return const <Ticket>[];
      }
      return items
          .whereType<Map<String, dynamic>>()
          .map(Ticket.fromJson)
          .toList(growable: false);
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  TicketsException _mapDioException(DioException e) {
    final resp = e.response;
    if (resp != null) {
      return _mapError(resp.statusCode ?? 0, resp.data);
    }
    return const TicketsException(
      'network_error',
      'No se pudo conectar con el servidor. Revisá tu conexión.',
    );
  }

  TicketsException _mapError(int status, Object? data) {
    if (data is Map<String, dynamic>) {
      final error = data['error'];
      if (error is Map<String, dynamic>) {
        final code = (error['code'] as String?) ?? 'unknown';
        final message =
            (error['message'] as String?) ?? _defaultMessage(status);
        return TicketsException(code, message);
      }
    }
    return TicketsException(_codeForStatus(status), _defaultMessage(status));
  }

  String _codeForStatus(int status) {
    switch (status) {
      case 401:
        return 'unauthorized';
      case 502:
        return 'upstream_unavailable';
      default:
        return 'unknown';
    }
  }

  String _defaultMessage(int status) {
    switch (status) {
      case 401:
        return 'Tu sesión expiró. Iniciá sesión de nuevo.';
      case 502:
        return 'El sistema UPICO no está disponible. Probá de nuevo.';
      default:
        return 'No se pudieron cargar las OTs.';
    }
  }
}
