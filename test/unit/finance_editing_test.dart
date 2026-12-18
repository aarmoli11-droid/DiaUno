import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/errors/app_failure.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/finance/application/finance_controller.dart';
import 'package:diauno/features/finance/data/finance_repository.dart';
import 'package:diauno/features/finance/domain/finance.dart';

SupabaseClient _client() => SupabaseClient(
  'http://127.0.0.1:54321',
  'test-anon-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

Transaction _transaction({
  String id = 'tx-1',
  String description = 'Café',
  PaymentStatus status = PaymentStatus.paid,
}) => Transaction(
  id: id,
  ownerId: 'owner-1',
  type: TransactionType.expense,
  category: 'comida',
  amount: 12.5,
  currency: 'EUR',
  description: description,
  occurredOn: const Date(2026, 3, 10),
  paymentStatus: status,
  projectId: 'project-1',
  subscriptionId: 'sub-1',
  dueDate: const Date(2026, 3, 20),
  reference: 'FACT-9',
  createdAt: DateTime.utc(2026, 3, 1, 12),
);

Subscription _subscription({
  String id = 'sub-1',
  String name = 'Netflix',
  String provider = 'Netflix Inc',
}) => Subscription(
  id: id,
  ownerId: 'owner-1',
  name: name,
  provider: provider,
  amount: 15.99,
  currency: 'EUR',
  billingCycle: BillingCycle.monthly,
  status: 'paused',
  isShared: true,
  createdAt: DateTime.utc(2026, 1, 2, 8),
  projectId: 'project-1',
  nextPaymentDate: const Date(2026, 4, 1),
  distributionCount: 3,
);

class _FakeFinanceRepository extends FinanceRepository {
  _FakeFinanceRepository(this.items, this.subscriptions) : super(_client());

  final List<Transaction> items;
  final List<Subscription> subscriptions;
  int transactionReads = 0;
  int subscriptionReads = 0;
  int transactionUpdates = 0;
  int subscriptionUpdates = 0;
  int transactionCreates = 0;
  int transactionDeletes = 0;
  Transaction? lastUpdatedTransaction;
  Subscription? lastUpdatedSubscription;

  @override
  Future<List<Transaction>> listTransactions({Date? from, Date? to}) async {
    transactionReads++;
    return List<Transaction>.from(items);
  }

  @override
  Future<List<Subscription>> listSubscriptions() async {
    subscriptionReads++;
    return List<Subscription>.from(subscriptions);
  }

  @override
  Future<void> updateTransaction(Transaction transaction) async {
    transactionUpdates++;
    lastUpdatedTransaction = transaction;
    final index = items.indexWhere((t) => t.id == transaction.id);
    if (index >= 0) items[index] = transaction;
  }

  @override
  Future<Transaction> createTransaction(Transaction transaction) async {
    transactionCreates++;
    return transaction;
  }

  @override
  Future<void> deleteTransaction(String id) async {
    transactionDeletes++;
  }

  @override
  Future<void> updateSubscription(Subscription subscription) async {
    subscriptionUpdates++;
    lastUpdatedSubscription = subscription;
    final index = subscriptions.indexWhere((s) => s.id == subscription.id);
    if (index >= 0) subscriptions[index] = subscription;
  }

  @override
  Future<Subscription> createSubscription(Subscription subscription) async {
    throw StateError('no debería crear suscripciones al editar');
  }
}

class _RouteClient extends http.BaseClient {
  _RouteClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

void main() {
  group('actualización parcial de finanzas', () {
    test('Transaction.toUpdate excluye campos inmutables y relaciones', () {
      final tx = _transaction(status: PaymentStatus.pending);
      final payload = tx.toUpdate();

      expect(payload, {
        'type': 'expense',
        'category': 'comida',
        'description': 'Café',
        'occurred_on': '2026-03-10',
        'payment_status': 'pending',
      });
      for (final forbidden in [
        'id',
        'owner_id',
        'created_by',
        'amount',
        'currency',
        'project_id',
        'subscription_id',
        'due_date',
        'reference',
        'created_at',
      ]) {
        expect(
          payload.containsKey(forbidden),
          isFalse,
          reason: '$forbidden no debe enviarse en el UPDATE',
        );
      }
    });

    test('Subscription.toUpdate conserva campos no editables', () {
      final payload = _subscription().toUpdate();

      expect(payload['name'], 'Netflix');
      expect(payload['currency'], 'EUR');
      expect(payload['status'], 'paused');
      expect(payload['project_id'], 'project-1');
      expect(payload['billing_cycle'], 'monthly');
      expect(payload['next_payment_date'], '2026-04-01');
      expect(payload.containsKey('id'), isFalse);
      expect(payload.containsKey('owner_id'), isFalse);
      expect(payload.containsKey('created_by'), isFalse);
      expect(payload.containsKey('created_at'), isFalse);
    });

    test(
      'updateTransaction envía un PATCH parcial al registro existente',
      () async {
        final requests = <http.BaseRequest>[];
        final bodies = <String>[];
        final client = SupabaseClient(
          'http://127.0.0.1:54321',
          'test-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: _RouteClient((request) async {
            requests.add(request);
            if (request is http.Request) bodies.add(request.body);
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              204,
              request: request,
            );
          }),
        );
        final tx = _transaction();

        await FinanceRepository(client).updateTransaction(tx);

        expect(requests, hasLength(1));
        final request = requests.single;
        expect(request.method, 'PATCH');
        expect(request.url.path, '/rest/v1/transactions');
        expect(request.url.queryParameters['id'], 'eq.tx-1');
        final body = jsonDecode(bodies.single) as Map<String, dynamic>;
        expect(body, tx.toUpdate());
        expect(body.containsKey('amount'), isFalse);
        expect(body.containsKey('owner_id'), isFalse);
      },
    );

    test(
      'updateSubscription envía PATCH y preserva moneda/estado/proyecto',
      () async {
        final requests = <http.BaseRequest>[];
        final bodies = <String>[];
        final client = SupabaseClient(
          'http://127.0.0.1:54321',
          'test-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: _RouteClient((request) async {
            requests.add(request);
            if (request is http.Request) bodies.add(request.body);
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              204,
              request: request,
            );
          }),
        );
        final sub = _subscription();

        await FinanceRepository(client).updateSubscription(sub);

        final request = requests.single;
        expect(request.method, 'PATCH');
        expect(request.url.path, '/rest/v1/subscriptions');
        expect(request.url.queryParameters['id'], 'eq.sub-1');
        final body = jsonDecode(bodies.single) as Map<String, dynamic>;
        expect(body['currency'], 'EUR');
        expect(body['status'], 'paused');
        expect(body['project_id'], 'project-1');
        expect(body.containsKey('owner_id'), isFalse);
      },
    );

    test(
      'updateTransaction de FinanceActions refresca lista y detalle',
      () async {
        final repo = _FakeFinanceRepository(
          [_transaction()],
          [_subscription()],
        );
        final container = ProviderContainer(
          overrides: [financeRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        const scope = (from: null, to: null);
        expect(
          (await container.read(
            transactionsProvider(scope).future,
          )).single.description,
          'Café',
        );
        expect(
          (await container.read(
            transactionDetailProvider('tx-1').future,
          ))?.description,
          'Café',
        );
        expect(repo.transactionReads, 1);

        final updated = _transaction(
          description: 'Café actualizado',
          status: PaymentStatus.pending,
        );
        await container
            .read(financeActionsProvider.notifier)
            .updateTransaction(updated);

        expect(repo.transactionUpdates, 1);
        expect(repo.transactionCreates, 0);
        expect(repo.transactionDeletes, 0);
        expect(repo.lastUpdatedTransaction?.id, 'tx-1');
        expect(repo.lastUpdatedTransaction?.amount, 12.5);
        expect(repo.lastUpdatedTransaction?.currency, 'EUR');
        expect(repo.lastUpdatedTransaction?.projectId, 'project-1');

        final refreshed = await container.read(
          transactionsProvider(scope).future,
        );
        expect(refreshed.single.description, 'Café actualizado');
        expect(refreshed.single.paymentStatus, PaymentStatus.pending);
        final detail = await container.read(
          transactionDetailProvider('tx-1').future,
        );
        expect(detail?.description, 'Café actualizado');
        expect(repo.transactionReads, 2);
      },
    );

    test(
      'updateSubscription de FinanceActions refresca suscripciones',
      () async {
        final repo = _FakeFinanceRepository(
          [_transaction()],
          [_subscription()],
        );
        final container = ProviderContainer(
          overrides: [financeRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        expect(
          (await container.read(subscriptionsProvider.future)).single.name,
          'Netflix',
        );
        expect(repo.subscriptionReads, 1);

        await container
            .read(financeActionsProvider.notifier)
            .updateSubscription(
              _subscription(name: 'Netflix Premium', provider: 'Netflix'),
            );

        expect(repo.subscriptionUpdates, 1);
        expect(repo.lastUpdatedSubscription?.id, 'sub-1');
        expect(repo.lastUpdatedSubscription?.currency, 'EUR');
        expect(repo.lastUpdatedSubscription?.status, 'paused');
        expect(repo.lastUpdatedSubscription?.projectId, 'project-1');
        expect(repo.lastUpdatedSubscription?.distributionCount, 3);
        expect(repo.transactionUpdates, 0);
        final refreshed = await container.read(subscriptionsProvider.future);
        expect(refreshed.single.name, 'Netflix Premium');
        expect(repo.subscriptionReads, 2);
      },
    );
  });

  test('errorMessageFor no filtra detalles crudos de excepciones', () {
    final raw = Exception(
      'PostgrestException(message: row-level security policy, code: 42501)',
    );
    final message = errorMessageFor(raw);
    expect(message, 'No tienes permiso para realizar esta acción.');
    expect(message.contains('PostgrestException'), isFalse);
    expect(message.contains('42501'), isFalse);
    expect(
      errorMessageFor(const ValidationFailure('Dato inválido.')),
      'Dato inválido.',
    );
  });
}
