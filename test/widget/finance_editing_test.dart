import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/errors/app_failure.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/theme/tokens.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/core/utils/money_x.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/finance/application/finance_controller.dart';
import 'package:diauno/features/finance/data/finance_repository.dart';
import 'package:diauno/features/finance/domain/finance.dart';
import 'package:diauno/features/finance/presentation/finance_screens.dart';
import 'package:diauno/features/projects/application/projects_controller.dart';
import 'package:diauno/features/projects/domain/project.dart';
import 'package:diauno/features/shared/presentation/shared_screen.dart';
import 'package:diauno/shared/widgets/async_view.dart';
import 'package:diauno/shared/widgets/skeleton.dart';

SupabaseClient _client() => SupabaseClient(
  'http://127.0.0.1:54321',
  'test-anon-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

const _user = User(
  id: 'owner-1',
  appMetadata: {},
  userMetadata: {'display_name': 'Prueba'},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: 'prueba@diauno.test',
);

final _today = Date.today();

Transaction _transaction({
  String id = 'tx-1',
  String ownerId = 'owner-1',
  String description = 'Café de la mañana',
  double amount = 12.5,
  String currency = 'EUR',
  PaymentStatus status = PaymentStatus.paid,
  String category = 'comida',
  TransactionType type = TransactionType.expense,
  Date? occurredOn,
}) => Transaction(
  id: id,
  ownerId: ownerId,
  type: type,
  category: category,
  amount: amount,
  currency: currency,
  description: description,
  occurredOn: occurredOn ?? _today,
  paymentStatus: status,
  projectId: 'project-1',
  subscriptionId: 'sub-vinculada',
  dueDate: _today.addDays(5),
  reference: 'REF-42',
  createdAt: DateTime.utc(2026, 1, 1, 10),
);

Subscription _subscription({
  String id = 'sub-1',
  String name = 'Netflix',
  String provider = 'Netflix Inc',
  double amount = 15.99,
}) => Subscription(
  id: id,
  ownerId: 'owner-1',
  name: name,
  provider: provider,
  amount: amount,
  currency: 'EUR',
  billingCycle: BillingCycle.monthly,
  status: 'paused',
  isShared: true,
  createdAt: DateTime.utc(2026, 1, 2, 8),
  projectId: 'project-1',
  nextPaymentDate: _today.addDays(10),
  distributionCount: 2,
);

class _FinanceFake extends FinanceRepository {
  _FinanceFake({
    List<Transaction>? transactions,
    List<Subscription>? subscriptions,
  }) : transactions = transactions ?? [_transaction()],
       subscriptions = subscriptions ?? [_subscription()],
       super(_client());

  final List<Transaction> transactions;
  final List<Subscription> subscriptions;

  int transactionReads = 0;
  int subscriptionReads = 0;
  int transactionUpdates = 0;
  int transactionCreates = 0;
  int transactionDeletes = 0;
  int subscriptionUpdates = 0;
  int subscriptionCreates = 0;
  int subscriptionDeletes = 0;
  int distributionSaves = 0;
  int searchCalls = 0;
  Transaction? lastUpdatedTransaction;
  Transaction? lastCreatedTransaction;
  Subscription? lastUpdatedSubscription;
  Subscription? lastCreatedSubscription;
  String? lastSearchQuery;
  List<(String id, String name)> profiles = const [('user-2', 'Ana López')];
  ({
    String sourceType,
    String sourceId,
    DistributionMode mode,
    List<({String? projectId, String? userId, double value})> shares,
  })?
  lastDistribution;

  Object? updateTransactionError;
  Object? deleteTransactionError;
  Object? updateSubscriptionError;
  Object? deleteSubscriptionError;
  Object? createSubscriptionError;
  Object? distributionSaveError;
  Object? searchError;
  Completer<List<Transaction>>? nextTransactions;
  Completer<List<Subscription>>? nextSubscriptions;
  Object? nextTransactionsError;
  Object? nextSubscriptionsError;

  @override
  Future<List<Transaction>> listTransactions({Date? from, Date? to}) async {
    transactionReads++;
    final pending = nextTransactions;
    if (pending != null) {
      nextTransactions = null;
      return pending.future;
    }
    final error = nextTransactionsError;
    if (error != null) {
      nextTransactionsError = null;
      throw error;
    }
    return List<Transaction>.from(transactions);
  }

  @override
  Future<List<Subscription>> listSubscriptions() async {
    subscriptionReads++;
    final pending = nextSubscriptions;
    if (pending != null) {
      nextSubscriptions = null;
      return pending.future;
    }
    final error = nextSubscriptionsError;
    if (error != null) {
      nextSubscriptionsError = null;
      throw error;
    }
    return List<Subscription>.from(subscriptions);
  }

  @override
  Future<Transaction> createTransaction(Transaction transaction) async {
    transactionCreates++;
    lastCreatedTransaction = transaction;
    final created = Transaction(
      id: 'tx-new',
      ownerId: transaction.ownerId,
      type: transaction.type,
      category: transaction.category,
      amount: transaction.amount,
      currency: transaction.currency,
      description: transaction.description,
      occurredOn: transaction.occurredOn,
      paymentStatus: transaction.paymentStatus,
      projectId: transaction.projectId,
      subscriptionId: transaction.subscriptionId,
      dueDate: transaction.dueDate,
      reference: transaction.reference,
      createdAt: transaction.createdAt,
    );
    transactions.add(created);
    return created;
  }

  @override
  Future<void> updateTransaction(Transaction transaction) async {
    transactionUpdates++;
    final error = updateTransactionError;
    if (error != null) throw error;
    lastUpdatedTransaction = transaction;
    final index = transactions.indexWhere((t) => t.id == transaction.id);
    if (index >= 0) transactions[index] = transaction;
  }

  @override
  Future<void> deleteTransaction(String id) async {
    transactionDeletes++;
    final error = deleteTransactionError;
    if (error != null) throw error;
    transactions.removeWhere((t) => t.id == id);
  }

  @override
  Future<Subscription> createSubscription(Subscription subscription) async {
    subscriptionCreates++;
    final error = createSubscriptionError;
    if (error != null) throw error;
    final created = Subscription(
      id: 'sub-new',
      ownerId: subscription.ownerId,
      name: subscription.name,
      provider: subscription.provider,
      amount: subscription.amount,
      currency: subscription.currency,
      billingCycle: subscription.billingCycle,
      status: subscription.status,
      isShared: subscription.isShared,
      createdAt: subscription.createdAt,
      projectId: subscription.projectId,
      nextPaymentDate: subscription.nextPaymentDate,
      distributionCount: subscription.distributionCount,
    );
    lastCreatedSubscription = created;
    subscriptions.add(created);
    return created;
  }

  @override
  Future<void> updateSubscription(Subscription subscription) async {
    subscriptionUpdates++;
    final error = updateSubscriptionError;
    if (error != null) throw error;
    lastUpdatedSubscription = subscription;
    final index = subscriptions.indexWhere((s) => s.id == subscription.id);
    if (index >= 0) subscriptions[index] = subscription;
  }

  @override
  Future<void> deleteSubscription(String id) async {
    subscriptionDeletes++;
    final error = deleteSubscriptionError;
    if (error != null) throw error;
    subscriptions.removeWhere((s) => s.id == id);
  }

  @override
  Future<void> saveDistribution({
    required String sourceType,
    required String sourceId,
    required DistributionMode mode,
    required List<({String? projectId, String? userId, double value})> shares,
  }) async {
    distributionSaves++;
    final error = distributionSaveError;
    if (error != null) throw error;
    lastDistribution = (
      sourceType: sourceType,
      sourceId: sourceId,
      mode: mode,
      shares: shares,
    );
  }

  @override
  Future<List<(String id, String name)>> searchDistributionProfiles(
    String query,
  ) async {
    searchCalls++;
    lastSearchQuery = query;
    final error = searchError;
    if (error != null) throw error;
    return profiles;
  }
}

Project _project({String id = 'project-1', String name = 'Casa'}) => Project(
  id: id,
  ownerId: 'owner-1',
  name: name,
  description: 'Proyecto de prueba',
  colorHex: '#2E6B4E',
  iconName: 'folder',
  status: 'active',
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
  progressPercent: 40,
  totalTasks: 5,
  completedTasks: 2,
  myRole: ProjectRole.owner,
);

GoRouter _router({String initialLocation = '/finance'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/finance',
        builder: (_, _) => const FinanceScreen(),
        routes: [
          GoRoute(
            path: 'new',
            builder: (_, _) => const TransactionFormScreen(),
          ),
          GoRoute(
            path: ':transactionId/edit',
            builder: (_, state) => TransactionFormScreen(
              transactionId: state.pathParameters['transactionId'],
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/shared',
        builder: (_, _) => const SharedScreen(),
        routes: [
          GoRoute(
            path: 'subscriptions/new',
            builder: (_, _) => const SubscriptionFormScreen(),
          ),
          GoRoute(
            path: 'subscriptions/:subscriptionId',
            builder: (_, state) => SubscriptionFormScreen(
              subscriptionId: state.pathParameters['subscriptionId'],
            ),
          ),
          GoRoute(
            path: 'distributions/subscription/:subscriptionId',
            builder: (_, state) => DistributionScreen(
              sourceType: 'subscription',
              sourceId: state.pathParameters['subscriptionId']!,
            ),
          ),
        ],
      ),
    ],
  );
}

Future<GoRouter> _pumpFinance(
  WidgetTester tester,
  _FinanceFake repo, {
  String initialLocation = '/finance',
  ThemeData? theme,
  Size size = const Size(1000, 1200),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
  });
  final router = _router(initialLocation: initialLocation);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        financeRepositoryProvider.overrideWithValue(repo),
        currentUserProvider.overrideWithValue(_user),
        projectsProvider.overrideWith((ref) async => [_project()]),
      ],
      child: MaterialApp.router(
        theme: theme ?? AppTheme.light(),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  setUpAll(() async {
    await initializeDateFormatting();
    await initializeDateFormatting('es', null);
  });

  group('edición de movimientos', () {
    testWidgets(
      'pulsar un movimiento abre edición con datos precargados y campos inmutables bloqueados',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(tester, repo);

        expect(
          find.byKey(const ValueKey('transaction-tile-tx-1')),
          findsOneWidget,
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-tile-tx-1')),
        );

        expect(router.state.uri.path, '/finance/tx-1/edit');
        expect(find.text('Editar movimiento'), findsOneWidget);
        expect(find.text('Guardar cambios'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('transaction-cancel-button')),
          findsOneWidget,
        );

        final description = tester.widget<TextFormField>(
          find.byKey(const ValueKey('transaction-description-field')),
        );
        expect(description.controller?.text, 'Café de la mañana');
        final amount = tester.widget<TextFormField>(
          find.byKey(const ValueKey('transaction-amount-field')),
        );
        expect(amount.controller?.text, '12.50');
        expect(amount.enabled, isFalse);
        final date = tester.widget<TextFormField>(
          find.byKey(const ValueKey('transaction-date-field')),
        );
        expect(date.controller?.text, _today.iso);
        final category = tester.widget<TextFormField>(
          find.byKey(const ValueKey('transaction-category-field')),
        );
        expect(category.controller?.text, 'comida');
        final currency = tester.widget<DropdownButtonFormField<String>>(
          find.byKey(const ValueKey('transaction-currency-field')),
        );
        expect(currency.initialValue, 'EUR');
        expect(currency.onChanged, isNull);
        final status = tester.widget<DropdownButtonFormField<PaymentStatus>>(
          find.byKey(const ValueKey('transaction-status-field')),
        );
        expect(status.initialValue, PaymentStatus.paid);
        expect(
          find.textContaining(
            'El importe y la moneda de un movimiento existente',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'guardar actualiza el registro existente una sola vez, refresca la lista y confirma',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(tester, repo);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-tile-tx-1')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('transaction-description-field')),
          'Café corregido',
        );
        await tester.enterText(
          find.byKey(const ValueKey('transaction-category-field')),
          'ocio',
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-save-button')),
        );

        expect(repo.transactionUpdates, 1);
        expect(repo.transactionCreates, 0);
        expect(repo.transactionDeletes, 0);
        expect(repo.transactionReads, 2);
        expect(router.state.uri.path, '/finance');
        expect(find.text('Movimiento actualizado.'), findsOneWidget);
        expect(find.text('Café corregido'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('transaction-tile-tx-1')),
            matching: find.text('Café corregido'),
          ),
          findsOneWidget,
        );

        final saved = repo.lastUpdatedTransaction!;
        expect(saved.id, 'tx-1');
        expect(saved.ownerId, 'owner-1');
        expect(saved.description, 'Café corregido');
        expect(saved.category, 'ocio');
        expect(saved.amount, 12.5);
        expect(saved.currency, 'EUR');
        expect(saved.type, TransactionType.expense);
        expect(saved.paymentStatus, PaymentStatus.paid);
        expect(saved.occurredOn, _today);
        expect(saved.projectId, 'project-1');
        expect(saved.subscriptionId, 'sub-vinculada');
        expect(saved.dueDate, _today.addDays(5));
        expect(saved.reference, 'REF-42');
        expect(saved.createdAt, DateTime.utc(2026, 1, 1, 10));
      },
    );

    testWidgets(
      'cambiar tipo, fecha y estado conserva el id y los campos no editables',
      (tester) async {
        final repo = _FinanceFake();
        await _pumpFinance(tester, repo);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-tile-tx-1')),
        );

        await tester.tap(find.text('Ingreso'));
        await tester.pumpAndSettle();
        final newDate = _today.addDays(-1).iso;
        await tester.enterText(
          find.byKey(const ValueKey('transaction-date-field')),
          newDate,
        );
        await tester.tap(
          find.byKey(const ValueKey('transaction-status-field')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pendiente').last);
        await tester.pumpAndSettle();
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-save-button')),
        );

        expect(repo.transactionUpdates, 1);
        expect(repo.transactionCreates, 0);
        final saved = repo.lastUpdatedTransaction!;
        expect(saved.id, 'tx-1');
        expect(saved.type, TransactionType.income);
        expect(saved.occurredOn.iso, newDate);
        expect(saved.paymentStatus, PaymentStatus.pending);
        expect(saved.amount, 12.5);
        expect(saved.currency, 'EUR');
        expect(saved.projectId, 'project-1');
        expect(saved.subscriptionId, 'sub-vinculada');
        expect(saved.reference, 'REF-42');
      },
    );

    testWidgets('cancelar cierra la edición sin guardar ni alterar la lista', (
      tester,
    ) async {
      final repo = _FinanceFake();
      final router = await _pumpFinance(tester, repo);

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('transaction-tile-tx-1')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('transaction-description-field')),
        'No debe guardarse',
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('transaction-cancel-button')),
      );

      expect(router.state.uri.path, '/finance');
      expect(repo.transactionUpdates, 0);
      expect(repo.transactionCreates, 0);
      expect(repo.transactions.single.description, 'Café de la mañana');
      expect(find.text('Café de la mañana'), findsOneWidget);
      expect(find.text('No debe guardarse'), findsNothing);
    });

    testWidgets(
      'un error de guardado se muestra comprensible y no cierra la edición',
      (tester) async {
        final repo = _FinanceFake()
          ..updateTransactionError = Exception(
            'PostgrestException(message: row-level security policy, code: 42501)',
          );
        final router = await _pumpFinance(tester, repo);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-tile-tx-1')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('transaction-description-field')),
          'Intento fallido',
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-save-button')),
        );

        expect(repo.transactionUpdates, 1);
        expect(repo.transactionCreates, 0);
        expect(router.state.uri.path, '/finance/tx-1/edit');
        expect(
          find.text('No tienes permiso para realizar esta acción.'),
          findsOneWidget,
        );
        expect(find.textContaining('PostgrestException'), findsNothing);
        expect(find.textContaining('row-level security'), findsNothing);
      },
    );

    testWidgets(
      'error al cargar el movimiento muestra error y Reintentar recupera los datos',
      (tester) async {
        final repo = _FinanceFake();
        // Sin lista previa cacheada: el detalle falla al abrir la edición.
        repo.nextTransactionsError = Exception('socket timeout');
        await _pumpFinance(tester, repo, initialLocation: '/finance/tx-1/edit');

        expect(find.byType(LoadErrorView), findsOneWidget);
        expect(find.text('No se pudo cargar'), findsOneWidget);
        expect(find.byType(SkeletonForm), findsNothing);

        await _tapVisible(tester, find.text('Reintentar'));

        expect(find.byType(LoadErrorView), findsNothing);
        expect(find.text('Editar movimiento'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('transaction-save-button')),
          findsOneWidget,
        );
        final description = tester.widget<TextFormField>(
          find.byKey(const ValueKey('transaction-description-field')),
        );
        expect(description.controller?.text, 'Café de la mañana');
        expect(repo.transactionReads, 2);
      },
    );

    testWidgets('movimiento ajeno no abre edición ni muestra eliminar', (
      tester,
    ) async {
      final repo = _FinanceFake(
        transactions: [_transaction(ownerId: 'otro-usuario')],
      );
      await _pumpFinance(tester, repo);

      final tile = tester.widget<ListTile>(
        find.byKey(const ValueKey('transaction-tile-tx-1')),
      );
      expect(tile.onTap, isNull);
      expect(
        find.byKey(const ValueKey('transaction-delete-tx-1')),
        findsNothing,
      );
    });

    testWidgets(
      'eliminar conserva la confirmación y permite cancelar o confirmar',
      (tester) async {
        final repo = _FinanceFake();
        await _pumpFinance(tester, repo);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-delete-tx-1')),
        );
        expect(find.text('Eliminar movimiento'), findsOneWidget);
        expect(
          find.textContaining('Esta acción no se puede deshacer.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(repo.transactionDeletes, 0);
        expect(find.text('Café de la mañana'), findsOneWidget);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-delete-tx-1')),
        );
        await tester.tap(find.text('Eliminar'));
        await tester.pumpAndSettle();
        expect(repo.transactionDeletes, 1);
        expect(find.text('Movimiento eliminado.'), findsOneWidget);
        expect(repo.transactions, isEmpty);
      },
    );
  });

  group('edición de suscripciones', () {
    testWidgets(
      'pulsar una suscripción precarga sus datos y guardar actualiza conservando id y campos fijos',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared',
        );

        await _tapVisible(tester, find.text('Netflix'));

        expect(router.state.uri.path, '/shared/subscriptions/sub-1');
        expect(find.text('Editar suscripción'), findsOneWidget);
        expect(find.text('Guardar cambios'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('subscription-delete-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('subscription-cancel-button')),
          findsOneWidget,
        );

        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('subscription-name-field')),
              )
              .controller
              ?.text,
          'Netflix',
        );
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('subscription-provider-field')),
              )
              .controller
              ?.text,
          'Netflix Inc',
        );
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('subscription-amount-field')),
              )
              .controller
              ?.text,
          '15.99',
        );

        await tester.enterText(
          find.byKey(const ValueKey('subscription-name-field')),
          'Netflix Premium',
        );
        await tester.enterText(
          find.byKey(const ValueKey('subscription-amount-field')),
          '19.99',
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('subscription-save-button')),
        );

        expect(repo.subscriptionUpdates, 1);
        expect(repo.subscriptionCreates, 0);
        expect(repo.subscriptionDeletes, 0);
        expect(repo.subscriptionReads, 2);
        expect(router.state.uri.path, '/shared');
        expect(find.text('Suscripción actualizada.'), findsOneWidget);
        expect(find.text('Netflix Premium'), findsOneWidget);
        expect(find.text('Netflix'), findsNothing);

        final saved = repo.lastUpdatedSubscription!;
        expect(saved.id, 'sub-1');
        expect(saved.name, 'Netflix Premium');
        expect(saved.provider, 'Netflix Inc');
        expect(saved.amount, 19.99);
        expect(saved.currency, 'EUR');
        expect(saved.billingCycle, BillingCycle.monthly);
        expect(saved.status, 'paused');
        expect(saved.isShared, isTrue);
        expect(saved.projectId, 'project-1');
        expect(saved.createdAt, DateTime.utc(2026, 1, 2, 8));
        expect(saved.ownerId, 'owner-1');
        expect(saved.distributionCount, 2);
      },
    );

    testWidgets('cancelar una suscripción no guarda cambios', (tester) async {
      final repo = _FinanceFake();
      final router = await _pumpFinance(
        tester,
        repo,
        initialLocation: '/shared',
      );

      await _tapVisible(tester, find.text('Netflix'));
      await tester.enterText(
        find.byKey(const ValueKey('subscription-name-field')),
        'Nombre descartado',
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('subscription-cancel-button')),
      );

      expect(router.state.uri.path, '/shared');
      expect(repo.subscriptionUpdates, 0);
      expect(repo.subscriptionCreates, 0);
      expect(find.text('Netflix'), findsOneWidget);
      expect(repo.subscriptions.single.name, 'Netflix');
    });

    testWidgets(
      'un error al guardar la suscripción se muestra sin cerrar el formulario',
      (tester) async {
        final repo = _FinanceFake()
          ..updateSubscriptionError = const PermissionFailure();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared',
        );

        await _tapVisible(tester, find.text('Netflix'));
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('subscription-save-button')),
        );

        expect(router.state.uri.path, '/shared/subscriptions/sub-1');
        expect(
          find.text('No tienes permiso para realizar esta acción.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('eliminar suscripción pide confirmación y conserva cancelar', (
      tester,
    ) async {
      final repo = _FinanceFake();
      final router = await _pumpFinance(
        tester,
        repo,
        initialLocation: '/shared',
      );

      await _tapVisible(tester, find.text('Netflix'));
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('subscription-delete-button')),
      );
      expect(find.text('Eliminar suscripción'), findsOneWidget);
      await tester.tap(find.text('Cancelar').last);
      await tester.pumpAndSettle();
      expect(repo.subscriptionDeletes, 0);
      expect(router.state.uri.path, '/shared/subscriptions/sub-1');

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('subscription-delete-button')),
      );
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();
      expect(repo.subscriptionDeletes, 1);
      expect(router.state.uri.path, '/shared');
      expect(find.text('Suscripción eliminada.'), findsOneWidget);
      expect(repo.subscriptions, isEmpty);
    });

    testWidgets('error al cargar la suscripción permite reintentar', (
      tester,
    ) async {
      final repo = _FinanceFake();
      repo.nextSubscriptionsError = Exception('connection reset');
      await _pumpFinance(
        tester,
        repo,
        initialLocation: '/shared/subscriptions/sub-1',
      );

      expect(find.byType(LoadErrorView), findsOneWidget);
      await _tapVisible(tester, find.text('Reintentar'));

      expect(find.byType(LoadErrorView), findsNothing);
      expect(find.text('Editar suscripción'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('subscription-name-field')),
            )
            .controller
            ?.text,
        'Netflix',
      );
      expect(repo.subscriptionReads, 2);
    });
  });

  group('distribución de costes', () {
    testWidgets(
      'muestra esqueleto de carga inicial y luego el formulario de cálculo',
      (tester) async {
        final repo = _FinanceFake();
        final pending = Completer<List<Subscription>>();
        repo.nextSubscriptions = pending;
        await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared/distributions/subscription/sub-1',
          size: const Size(390, 900),
        );

        await tester.pump();
        expect(find.byType(SkeletonForm), findsOneWidget);
        expect(find.text('Distribuir coste'), findsOneWidget);

        pending.complete([_subscription()]);
        await tester.pumpAndSettle();

        expect(find.byType(SkeletonForm), findsNothing);
        expect(
          find.textContaining(
            'Total a repartir: ${formatMoney(15.99, currency: 'EUR')}',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('El gasto original no se duplica.'),
          findsOneWidget,
        );
        expect(find.text('Guardar distribución'), findsOneWidget);
        expect(find.text('Editar suscripción'), findsNothing);
        expect(find.text('Editar movimiento'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'error de carga en distribución muestra Reintentar y se recupera',
      (tester) async {
        final repo = _FinanceFake();
        repo.nextSubscriptionsError = const NetworkFailure();
        await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared/distributions/subscription/sub-1',
        );

        expect(find.byType(LoadErrorView), findsOneWidget);
        expect(find.text('No se pudo cargar'), findsOneWidget);
        expect(find.byType(SkeletonForm), findsNothing);

        await _tapVisible(tester, find.text('Reintentar'));

        expect(find.byType(LoadErrorView), findsNothing);
        expect(find.textContaining('Total a repartir'), findsOneWidget);
        expect(repo.subscriptionReads, 2);
      },
    );

    testWidgets(
      'guardar una distribución persiste sólo las participaciones derivadas',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared/distributions/subscription/sub-1',
          size: const Size(1000, 1200),
        );

        // Selecciona el proyecto real y añade una participación en partes iguales.
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Casa').last);
        await tester.pumpAndSettle();
        await _tapVisible(tester, find.byTooltip('Añadir'));
        await tester.pumpAndSettle();

        expect(find.text('Vista previa'), findsOneWidget);
        await _tapVisible(tester, find.text('Guardar distribución'));

        expect(repo.distributionSaves, 1);
        expect(repo.lastDistribution?.sourceType, 'subscription');
        expect(repo.lastDistribution?.sourceId, 'sub-1');
        expect(repo.lastDistribution?.mode, DistributionMode.equal);
        expect(repo.lastDistribution?.shares, [
          (projectId: 'project-1', userId: null, value: 1.0),
        ]);
        expect(repo.subscriptionUpdates, 0);
        expect(repo.transactionCreates, 0);
        expect(repo.transactionUpdates, 0);
        expect(find.text('Distribución guardada.'), findsOneWidget);
        expect(router.state.uri.path, '/shared');
      },
    );

    testWidgets('origen inexistente muestra error sin formulario de reparto', (
      tester,
    ) async {
      final repo = _FinanceFake(subscriptions: []);
      await _pumpFinance(
        tester,
        repo,
        initialLocation: '/shared/distributions/subscription/sub-ajena',
      );

      expect(find.byType(LoadErrorView), findsOneWidget);
      expect(
        find.text(
          'No encontramos esa suscripción o ya no tienes acceso a ella.',
        ),
        findsOneWidget,
      );
      expect(find.text('Guardar distribución'), findsNothing);
      expect(find.text('Sin participantes'), findsNothing);
    });

    testWidgets(
      'destinatario duplicado se rechaza y un fallo al guardar no cierra',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared/distributions/subscription/sub-1',
          size: const Size(1000, 1200),
        );

        Future<void> pickProject() async {
          await tester.tap(find.byType(DropdownButtonFormField<String>));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Casa').last);
          await tester.pumpAndSettle();
        }

        await pickProject();
        await _tapVisible(tester, find.byTooltip('Añadir'));
        await pickProject();
        await _tapVisible(tester, find.byTooltip('Añadir'));

        expect(find.text('Ese destinatario ya está añadido.'), findsOneWidget);
        expect(repo.distributionSaves, 0);

        repo.distributionSaveError = const NetworkFailure();
        await _tapVisible(tester, find.text('Guardar distribución'));

        expect(repo.distributionSaves, 1);
        expect(
          find.text('Sin conexión. Los cambios quedarán pendientes.'),
          findsOneWidget,
        );
        expect(
          router.state.uri.path,
          '/shared/distributions/subscription/sub-1',
        );
        expect(find.text('Guardar distribución'), findsOneWidget);
      },
    );

    testWidgets(
      'búsqueda de persona espera el debounce, muestra resultados y guarda el id real',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared/distributions/subscription/sub-1',
          size: const Size(1000, 1200),
        );

        await tester.tap(find.text('Persona'));
        await tester.pumpAndSettle();
        final searchField = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.labelText == 'Buscar persona por nombre visible',
        );
        await tester.enterText(searchField, 'An');
        await tester.pump(const Duration(milliseconds: 100));
        expect(repo.searchCalls, 0);

        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(repo.searchCalls, 1);
        expect(repo.lastSearchQuery, 'An');

        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ana López').last);
        await tester.pumpAndSettle();
        await _tapVisible(tester, find.byTooltip('Añadir'));

        expect(find.text('Vista previa'), findsOneWidget);
        await _tapVisible(tester, find.text('Guardar distribución'));

        expect(repo.lastDistribution?.shares, [
          (projectId: null, userId: 'user-2', value: 1.0),
        ]);
        expect(find.text('Distribución guardada.'), findsOneWidget);
        expect(router.state.uri.path, '/shared');
      },
    );

    testWidgets('error en búsqueda de persona se muestra y limpia resultados', (
      tester,
    ) async {
      final repo = _FinanceFake()..searchError = const NetworkFailure();
      await _pumpFinance(
        tester,
        repo,
        initialLocation: '/shared/distributions/subscription/sub-1',
        size: const Size(1000, 1200),
      );

      await tester.tap(find.text('Persona'));
      await tester.pumpAndSettle();
      final searchField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.labelText == 'Buscar persona por nombre visible',
      );
      await tester.enterText(searchField, 'An');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(repo.searchCalls, 1);
      expect(
        find.text('Sin conexión. Los cambios quedarán pendientes.'),
        findsOneWidget,
      );
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    });
  });

  group('creación de finanzas', () {
    testWidgets(
      'nuevo movimiento valida la fecha, acepta coma decimal y registra una vez',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/finance/new',
        );

        await tester.enterText(
          find.byKey(const ValueKey('transaction-description-field')),
          'Café',
        );
        await tester.enterText(
          find.byKey(const ValueKey('transaction-amount-field')),
          '12,50',
        );
        await tester.enterText(
          find.byKey(const ValueKey('transaction-date-field')),
          '2026-12-40',
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-save-button')),
        );

        expect(find.text('Usa el formato YYYY-MM-DD'), findsOneWidget);
        expect(repo.transactionCreates, 0);

        await tester.enterText(
          find.byKey(const ValueKey('transaction-date-field')),
          _today.iso,
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('transaction-save-button')),
        );

        expect(repo.transactionCreates, 1);
        expect(repo.lastCreatedTransaction?.amount, 12.5);
        expect(repo.lastCreatedTransaction?.description, 'Café');
        expect(repo.lastCreatedTransaction?.occurredOn, _today);
        expect(router.state.uri.path, '/finance');
      },
    );

    testWidgets(
      'nueva suscripción valida la fecha y al crear abre su distribución',
      (tester) async {
        final repo = _FinanceFake();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared/subscriptions/new',
        );

        expect(find.text('Nueva suscripción'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('subscription-name-field')),
          'Spotify',
        );
        await tester.enterText(
          find.byKey(const ValueKey('subscription-provider-field')),
          'Spotify AB',
        );
        await tester.enterText(
          find.byKey(const ValueKey('subscription-amount-field')),
          '9,99',
        );
        final nextPaymentField = find.widgetWithText(
          TextFormField,
          'Próximo pago (YYYY-MM-DD)',
        );
        await tester.enterText(nextPaymentField, '2026-02-30');
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('subscription-save-button')),
        );

        expect(find.text('Usa el formato YYYY-MM-DD'), findsOneWidget);
        expect(repo.subscriptionCreates, 0);

        final nextPayment = _today.addDays(7).iso;
        await tester.enterText(nextPaymentField, nextPayment);
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('subscription-save-button')),
        );

        expect(repo.subscriptionCreates, 1);
        final created = repo.lastCreatedSubscription!;
        expect(created.id, 'sub-new');
        expect(created.name, 'Spotify');
        expect(created.provider, 'Spotify AB');
        expect(created.amount, 9.99);
        expect(created.nextPaymentDate?.iso, nextPayment);
        expect(created.ownerId, 'owner-1');
        expect(
          router.state.uri.path,
          '/shared/distributions/subscription/sub-new',
        );
        expect(find.text('Distribuir coste'), findsOneWidget);
        expect(find.textContaining('Total a repartir'), findsOneWidget);
      },
    );

    testWidgets(
      'error al crear suscripción no navega y conserva el formulario',
      (tester) async {
        final repo = _FinanceFake()
          ..createSubscriptionError = const NetworkFailure();
        final router = await _pumpFinance(
          tester,
          repo,
          initialLocation: '/shared/subscriptions/new',
        );

        await tester.enterText(
          find.byKey(const ValueKey('subscription-name-field')),
          'Spotify',
        );
        await tester.enterText(
          find.byKey(const ValueKey('subscription-amount-field')),
          '9.99',
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('subscription-save-button')),
        );

        expect(repo.subscriptionCreates, 1);
        expect(
          find.text('Sin conexión. Los cambios quedarán pendientes.'),
          findsOneWidget,
        );
        expect(router.state.uri.path, '/shared/subscriptions/new');
        expect(find.text('Nueva suscripción'), findsOneWidget);
      },
    );
  });

  testWidgets(
    'la edición de movimiento mantiene el centrado en móvil y escritorio',
    (tester) async {
      final repo = _FinanceFake();
      for (final width in [320.0, 1440.0]) {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        final router = _router(initialLocation: '/finance/tx-1/edit');
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              financeRepositoryProvider.overrideWithValue(repo),
              currentUserProvider.overrideWithValue(_user),
            ],
            child: MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final rect = tester.getRect(
          find.byKey(const ValueKey('transaction-description-field')),
        );
        expect(rect.width, lessThanOrEqualTo(620));
        final center = rect.left + rect.width / 2;
        expect((center - width / 2).abs(), lessThanOrEqualTo(1.5));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
      tester.view.resetPhysicalSize();
      tester.view.devicePixelRatio = 1;
    },
  );

  group('filtro temporal de finanzas', () {
    const opciones = <(FinancePeriod, String, String)>[
      (FinancePeriod.day, 'Día', 'day'),
      (FinancePeriod.week, 'Semana', 'week'),
      (FinancePeriod.month, 'Mes', 'month'),
      (FinancePeriod.range, 'Rango', 'range'),
    ];

    BoxDecoration periodDecoration(WidgetTester tester, String name) {
      final widget = tester.widget<AnimatedContainer>(
        find.byKey(ValueKey('finance-period-$name')),
      );
      return widget.decoration! as BoxDecoration;
    }

    void expectSelectedCheck(String? activeName) {
      for (final (_, _, name) in opciones) {
        final check = find.byKey(ValueKey('finance-period-check-$name'));
        if (name == activeName) {
          expect(check, findsOneWidget, reason: 'check activo en $name');
        } else {
          expect(check, findsNothing, reason: 'sin check en $name');
        }
        expect(
          find.byKey(ValueKey('finance-period-check-slot-$name')),
          findsOneWidget,
          reason: 'el hueco del check está reservado en $name',
        );
      }
    }

    void expectPillRow(WidgetTester tester, String key, Palette p) {
      final row = find.byKey(ValueKey(key));
      expect(row, findsOneWidget);
      expect(tester.getSize(row).height, 40);
      final container = tester.widget<Container>(row);
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.color, p.surface);
      expect(decoration.borderRadius, BorderRadius.circular(AppRadius.pill));
      final foreground = container.foregroundDecoration! as BoxDecoration;
      expect(foreground.borderRadius, BorderRadius.circular(AppRadius.pill));
      final border = foreground.border! as Border;
      expect(border.top.width, 1);
      expect(border.top.color, p.border);
    }

    testWidgets(
      'muestra Día, Semana, Mes y Rango con el hueco del check reservado y solo marca la activa',
      (tester) async {
        final repo = _FinanceFake();
        await _pumpFinance(tester, repo);
        final p = AppColors.light;

        for (final (_, label, name) in opciones) {
          final option = find.byKey(ValueKey('finance-period-$name'));
          expect(option, findsOneWidget);
          expect(find.text(label), findsOneWidget);
          final animated = tester.widget<AnimatedContainer>(option);
          expect(animated.duration, const Duration(milliseconds: 140));
          expect(animated.curve, Curves.easeOut);
          expect(animated.transform, isNull);
          expect(tester.getSize(option).height, 40);
          expect(
            tester.getSize(
              find.byKey(ValueKey('finance-period-check-slot-$name')),
            ),
            const Size(18, 18),
          );
          expect(
            find.descendant(of: option, matching: find.byType(InkWell)),
            findsOneWidget,
          );
          final ink = tester.widget<InkWell>(
            find.descendant(of: option, matching: find.byType(InkWell)),
          );
          expect(ink.hoverColor, Colors.transparent);
          expect(ink.focusColor, Colors.transparent);
          expect(ink.splashColor, Colors.transparent);
          expect(ink.highlightColor, Colors.transparent);
          expect(ink.splashFactory, same(NoSplash.splashFactory));
          expect(tester.widget<Text>(find.text(label)).style?.color, p.text);
        }
        expectPillRow(tester, 'finance-period-row-0', p);
        expectSelectedCheck('month');

        final active = periodDecoration(tester, 'month');
        expect(active.color, p.surfaceMuted);
        expect(active.border, isNull);
        expect(active.boxShadow ?? const <BoxShadow>[], isEmpty);
        final inactive = periodDecoration(tester, 'day');
        expect(inactive.color, p.surface);
        expect(inactive.border, isNull);
        expect(inactive.boxShadow ?? const <BoxShadow>[], isEmpty);

        final activeCheck = tester.widget<Icon>(
          find.byKey(const ValueKey('finance-period-check-month')),
        );
        expect(activeCheck.icon, Icons.check);
        expect(activeCheck.size, 18);
        expect(activeCheck.color, p.text);

        final rectsBefore = <String, Rect>{
          for (final (_, _, name) in opciones) ...{
            'button-$name': tester.getRect(
              find.byKey(ValueKey('finance-period-$name')),
            ),
            'slot-$name': tester.getRect(
              find.byKey(ValueKey('finance-period-check-slot-$name')),
            ),
          },
          for (final (_, label, _) in opciones)
            'label-$label': tester.getRect(find.text(label)),
        };

        await tester.tap(find.byKey(const ValueKey('finance-period-day')));
        await tester.pumpAndSettle();

        expectSelectedCheck('day');
        expect(periodDecoration(tester, 'day').color, p.surfaceMuted);
        expect(periodDecoration(tester, 'month').color, p.surface);
        final dayCheck = tester.widget<Icon>(
          find.byKey(const ValueKey('finance-period-check-day')),
        );
        expect(dayCheck.icon, Icons.check);
        expect(dayCheck.size, 18);
        expect(dayCheck.color, p.text);

        for (final (_, _, name) in opciones) {
          expect(
            tester.getRect(find.byKey(ValueKey('finance-period-$name'))),
            rectsBefore['button-$name'],
            reason: 'el tamaño y la posición de $name no deben cambiar',
          );
          expect(
            tester.getRect(
              find.byKey(ValueKey('finance-period-check-slot-$name')),
            ),
            rectsBefore['slot-$name'],
            reason: 'el hueco del check de $name debe ser estable',
          );
        }
        for (final (_, label, _) in opciones) {
          expect(
            tester.getRect(find.text(label)),
            rectsBefore['label-$label'],
            reason: 'el texto $label no debe desplazarse',
          );
        }
        expect(repo.transactionReads, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Día, Semana y Mes filtran los movimientos reales sin repetir consultas',
      (tester) async {
        final today = _today;
        final transactions = [
          _transaction(id: 'tx-hoy', description: 'Hoy', occurredOn: today),
          _transaction(
            id: 'tx-ayer',
            description: 'Ayer',
            occurredOn: today.addDays(-1),
          ),
          _transaction(
            id: 'tx-mes-actual',
            description: 'Inicio de mes',
            occurredOn: Date(today.year, today.month, 1),
          ),
          _transaction(
            id: 'tx-mes-anterior',
            description: 'Mes anterior',
            occurredOn: Date(today.year, today.month, 1).addDays(-15),
          ),
          _transaction(
            id: 'tx-ano-inicio',
            description: 'Inicio de año',
            occurredOn: Date(today.year, 1, 1),
          ),
          _transaction(
            id: 'tx-ano-fin',
            description: 'Fin de año',
            occurredOn: Date(today.year, 12, 31),
          ),
          _transaction(
            id: 'tx-ano-anterior',
            description: 'Año anterior',
            occurredOn: Date(today.year - 1, 12, 31),
          ),
          _transaction(
            id: 'tx-ano-siguiente',
            description: 'Año siguiente',
            occurredOn: Date(today.year + 1, 1, 1),
          ),
        ];
        final repo = _FinanceFake(transactions: transactions);
        await _pumpFinance(tester, repo);

        Set<String> expected(FinancePeriod period) => filterTransactions(
          transactions,
          period,
          today: today,
        ).map((t) => t.id).toSet();

        void expectVisible(Set<String> ids, FinancePeriod period) {
          for (final transaction in transactions) {
            expect(
              find.byKey(ValueKey('transaction-tile-${transaction.id}')),
              ids.contains(transaction.id) ? findsOneWidget : findsNothing,
              reason: 'periodo ${period.name}: ${transaction.id}',
            );
          }
        }

        // Por defecto se muestra el mes en curso.
        expectSelectedCheck('month');
        expectVisible(expected(FinancePeriod.month), FinancePeriod.month);
        expect(
          find.byKey(const ValueKey('transaction-tile-tx-hoy')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('transaction-tile-tx-mes-anterior')),
          findsNothing,
        );
        expect(repo.transactionReads, 1);

        await tester.tap(find.byKey(const ValueKey('finance-period-day')));
        await tester.pumpAndSettle();
        expectSelectedCheck('day');
        expectVisible(expected(FinancePeriod.day), FinancePeriod.day);
        expect(
          find.byKey(const ValueKey('transaction-tile-tx-hoy')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('transaction-tile-tx-ayer')),
          findsNothing,
        );

        await tester.tap(find.byKey(const ValueKey('finance-period-week')));
        await tester.pumpAndSettle();
        expectSelectedCheck('week');
        expectVisible(expected(FinancePeriod.week), FinancePeriod.week);
        expect(
          find.byKey(const ValueKey('transaction-tile-tx-mes-anterior')),
          findsNothing,
        );

        await tester.tap(find.byKey(const ValueKey('finance-period-month')));
        await tester.pumpAndSettle();
        expectSelectedCheck('month');
        expectVisible(expected(FinancePeriod.month), FinancePeriod.month);
        expect(repo.transactionReads, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Rango abre el selector, aplica el rango y conserva el filtro al cancelar',
      (tester) async {
        final today = _today;
        Date dayInMonth(int day) => Date(today.year, today.month, day);
        final transactions = [
          _transaction(id: 'tx-hoy', description: 'Hoy', occurredOn: today),
          _transaction(
            id: 'tx-dia-05',
            description: 'Día 5',
            occurredOn: dayInMonth(5),
          ),
          _transaction(
            id: 'tx-dia-10',
            description: 'Día 10',
            occurredOn: dayInMonth(10),
          ),
          _transaction(
            id: 'tx-dia-15',
            description: 'Día 15',
            occurredOn: dayInMonth(15),
          ),
          _transaction(
            id: 'tx-dia-20',
            description: 'Día 20',
            occurredOn: dayInMonth(20),
          ),
          _transaction(
            id: 'tx-dia-25',
            description: 'Día 25',
            occurredOn: dayInMonth(25),
          ),
        ];
        final repo = _FinanceFake(transactions: transactions);
        await _pumpFinance(tester, repo);

        Set<String> visibleFor(FinancePeriod period, {int? from, int? to}) {
          return filterTransactions(
            transactions,
            period,
            start: from == null ? null : dayInMonth(from),
            end: to == null ? null : dayInMonth(to),
            today: today,
          ).map((t) => t.id).toSet();
        }

        void expectVisible(Set<String> ids, String reason) {
          for (final transaction in transactions) {
            expect(
              find.byKey(ValueKey('transaction-tile-${transaction.id}')),
              ids.contains(transaction.id) ? findsOneWidget : findsNothing,
              reason: '$reason: ${transaction.id}',
            );
          }
        }

        // Al cancelar Rango se conserva el periodo y el filtro activos.
        await tester.tap(find.byKey(const ValueKey('finance-period-day')));
        await tester.pumpAndSettle();
        expectSelectedCheck('day');
        expectVisible(visibleFor(FinancePeriod.day), 'día inicial');

        await tester.tap(find.byKey(const ValueKey('finance-period-range')));
        await tester.pumpAndSettle();
        expect(find.byType(DateRangePickerDialog), findsOneWidget);
        expectSelectedCheck('day');
        expect(find.byType(CloseButton), findsOneWidget);
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        expect(find.byType(DateRangePickerDialog), findsNothing);
        expectSelectedCheck('day');
        expectVisible(visibleFor(FinancePeriod.day), 'día tras cancelar');
        expect(repo.transactionReads, 1);

        // Aplicar un rango personalizado.
        // En el calendario se montan meses siguientes en caché; el primero en
        // el árbol es el mes visible.
        Finder visibleDay(int day) => find.text('$day').hitTestable().first;

        await tester.tap(find.byKey(const ValueKey('finance-period-range')));
        await tester.pumpAndSettle();
        expect(find.byType(DateRangePickerDialog), findsOneWidget);
        final day10 = visibleDay(10);
        final day20 = visibleDay(20);
        expect(day10, findsOneWidget);
        expect(day20, findsOneWidget);
        await tester.tap(day10);
        await tester.pump();
        await tester.tap(day20);
        await tester.pump();
        await tester.tap(find.text('Aplicar').hitTestable());
        await tester.pumpAndSettle();
        expect(find.byType(DateRangePickerDialog), findsNothing);
        expectSelectedCheck('range');
        expectVisible(
          visibleFor(FinancePeriod.range, from: 10, to: 20),
          'rango 10-20',
        );
        expect(repo.transactionReads, 1);

        // Cancelar un nuevo rango no borra el rango ya aplicado.
        await tester.tap(find.byKey(const ValueKey('finance-period-range')));
        await tester.pumpAndSettle();
        expect(find.byType(DateRangePickerDialog), findsOneWidget);
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        expect(find.byType(DateRangePickerDialog), findsNothing);
        expectSelectedCheck('range');
        expectVisible(
          visibleFor(FinancePeriod.range, from: 10, to: 20),
          'rango 10-20 tras cancelar',
        );

        // Se puede aplicar un rango distinto sobre el anterior.
        await tester.tap(find.byKey(const ValueKey('finance-period-range')));
        await tester.pumpAndSettle();
        final day5 = visibleDay(5);
        final day15 = visibleDay(15);
        expect(day5, findsOneWidget);
        expect(day15, findsOneWidget);
        await tester.tap(day5);
        await tester.pump();
        await tester.tap(day15);
        await tester.pump();
        await tester.tap(find.text('Aplicar').hitTestable());
        await tester.pumpAndSettle();
        expectSelectedCheck('range');
        expectVisible(
          visibleFor(FinancePeriod.range, from: 5, to: 15),
          'rango 5-15',
        );
        expect(repo.transactionReads, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'se adapta sin desbordes ni desplazamientos de móvil a escritorio',
      (tester) async {
        for (final width in [320.0, 390.0, 768.0, 1200.0]) {
          final repo = _FinanceFake();
          await _pumpFinance(tester, repo, size: Size(width, 900));
          expect(tester.takeException(), isNull, reason: 'ancho $width');

          final selector = find.byKey(
            const ValueKey('finance-period-selector'),
          );
          expect(selector, findsOneWidget);
          expect(
            find.descendant(
              of: selector,
              matching: find.byType(SingleChildScrollView),
            ),
            findsNothing,
            reason: 'el selector no debe depender de scroll horizontal',
          );
          final selectorRect = tester.getRect(selector);
          expect(selectorRect.left, greaterThanOrEqualTo(0));
          expect(selectorRect.right, lessThanOrEqualTo(width));
          expect(selectorRect.height, width < 480 ? 88 : 40);

          final buttons = <String, Rect>{
            for (final (_, _, name) in opciones)
              name: tester.getRect(
                find.byKey(ValueKey('finance-period-$name')),
              ),
          };
          for (final (_, label, _) in opciones) {
            expect(find.text(label), findsOneWidget);
            final textRect = tester.getRect(find.text(label));
            expect(textRect.left, greaterThanOrEqualTo(0));
            expect(textRect.right, lessThanOrEqualTo(width));
            expect(textRect.bottom, lessThanOrEqualTo(900));
          }

          if (width < 480) {
            expect(selectorRect.left, closeTo(16, 0.5));
            expect(selectorRect.width, closeTo(width - 32, 0.5));
            // Dos filas de dos opciones iguales.
            expect(buttons['day']!.top, buttons['week']!.top);
            expect(buttons['month']!.top, buttons['range']!.top);
            expect(buttons['month']!.top, greaterThan(buttons['day']!.bottom));
            expect(buttons['day']!.width, closeTo(buttons['week']!.width, 0.5));
            expect(
              buttons['month']!.width,
              closeTo(buttons['range']!.width, 0.5),
            );
            expectPillRow(tester, 'finance-period-row-0', AppColors.light);
            expectPillRow(tester, 'finance-period-row-2', AppColors.light);
          } else {
            expect(selectorRect.width, closeTo(560, 0.5));
            expect(selectorRect.left, closeTo((width - 560) / 2, 0.5));
            for (final (_, _, name) in opciones) {
              expect(buttons[name]!.top, closeTo(buttons['day']!.top, 0.5));
              expect(buttons[name]!.height, 40);
            }
            expect(
              buttons['day']!.width,
              closeTo(buttons['range']!.width, 0.5),
            );
            expectPillRow(tester, 'finance-period-row-0', AppColors.light);
            expect(
              find.byKey(const ValueKey('finance-period-row-2')),
              findsNothing,
            );
          }

          final slots = <String, Rect>{
            for (final (_, _, name) in opciones)
              name: tester.getRect(
                find.byKey(ValueKey('finance-period-check-slot-$name')),
              ),
          };
          await tester.tap(find.byKey(const ValueKey('finance-period-day')));
          await tester.pumpAndSettle();
          expectSelectedCheck('day');
          for (final (_, _, name) in opciones) {
            expect(
              tester.getRect(find.byKey(ValueKey('finance-period-$name'))),
              buttons[name],
              reason: 'ancho $width: $name no debe moverse al activarse',
            );
            expect(
              tester.getRect(
                find.byKey(ValueKey('finance-period-check-slot-$name')),
              ),
              slots[name],
              reason: 'ancho $width: hueco $name estable',
            );
          }
          expect(tester.takeException(), isNull, reason: 'ancho $width');
        }
      },
    );

    testWidgets('usa los tokens del tema oscuro en el filtro temporal', (
      tester,
    ) async {
      final repo = _FinanceFake();
      await _pumpFinance(tester, repo, theme: AppTheme.dark());
      final p = AppColors.dark;
      expect(p.surface, isNot(AppColors.light.surface));
      expectPillRow(tester, 'finance-period-row-0', p);

      final active = periodDecoration(tester, 'month');
      expect(active.color, p.surfaceMuted);
      final inactive = periodDecoration(tester, 'day');
      expect(inactive.color, p.surface);

      final check = tester.widget<Icon>(
        find.byKey(const ValueKey('finance-period-check-month')),
      );
      expect(check.icon, Icons.check);
      expect(check.size, 18);
      expect(check.color, p.text);
      expect(tester.widget<Text>(find.text('Mes')).style?.color, p.text);
      expect(tester.widget<Text>(find.text('Día')).style?.color, p.text);

      await tester.tap(find.byKey(const ValueKey('finance-period-week')));
      await tester.pumpAndSettle();
      expectSelectedCheck('week');
      expect(periodDecoration(tester, 'week').color, p.surfaceMuted);
      expect(periodDecoration(tester, 'month').color, p.surface);
      expect(tester.takeException(), isNull);
    });
  });
}
