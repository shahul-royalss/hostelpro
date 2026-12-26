/// One small PG, for looking at and testing whole shells: a tenant who owes, an owner and a warden
/// with people waiting, a manager with jobs. `quiet` is the same PG on a day with nothing to do.
library;

import 'package:mobile/core/auth/auth_controller.dart';
import 'package:mobile/core/auth/session.dart';
import 'package:mobile/data/models/models.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/models/stay.dart';
import 'package:mobile/data/models/tenant_admin.dart';
import 'package:mobile/data/models/workspace_category.dart';
import 'package:mobile/data/people_providers.dart';
import 'package:mobile/data/providers.dart';
import 'package:mobile/data/repositories/payments_repository.dart';
import 'package:mobile/data/repositories/pg_profile_repository.dart' show myReviewProvider;
import 'package:mobile/data/repositories/staff_request_repository.dart';
import 'package:mobile/data/repositories/stay_repository.dart';
import 'package:mobile/data/repositories/tenant_admin_repository.dart';
import 'package:mobile/features/auth/email_verification_service.dart';
import 'package:mobile/features/manager/data/manager_models.dart';
import 'package:mobile/features/manager/data/manager_providers.dart';
import 'package:mobile/features/owner/owner_providers.dart';
import 'package:mobile/features/owner/staff/staff_providers.dart';
import 'package:mobile/features/student/student_providers.dart';
import 'package:mobile/features/warden/data/warden_providers.dart';

import 'fake_verification.dart';

const roleHostelId = 'h-1';
final _now = DateTime.now();
final _month = '${_now.year}-${_now.month.toString().padLeft(2, '0')}';
DateTime _ago(int days) => DateTime.now().subtract(Duration(days: days));
PagedResult<T> _page<T>(List<T> items) =>
    PagedResult<T>(items: items, page: 0, pageSize: 20, hasMore: false);

HostelStats roleStats({bool quiet = false}) => HostelStats(
      totalBeds: 48,
      occupiedBeds: quiet ? 40 : 38,
      activeStudents: 40,
      openComplaints: quiet ? 0 : 3,
      feesCollected: quiet ? 240000 : 186000,
      feesPending: quiet ? 0 : 54000,
      studentsPaid: quiet ? 40 : 31,
      studentsUnpaid: quiet ? 0 : 9,
      pendingLeaves: quiet ? 0 : 1,
      visitorsToday: 4,
      pendingTasks: quiet ? 0 : 2,
      revenueToday: 1200,
      expensesToday: 850,
      revenueMonth: 18500,
      expensesMonth: 62400,
      subscriptionState: SubscriptionState.active,
    );

final _me = Student(
  id: 's-1',
  hostelId: roleHostelId,
  userId: 'u-student',
  fullName: 'Rohan Das',
  phone: '9000000004',
  guardianName: 'Sunil Das',
  guardianPhone: '9000000005',
  permanentAddress: '14, Lake Road, Jaipur',
  idProofType: 'Aadhaar',
  dateOfJoining: DateTime(_now.year - 1, 3, 7),
  monthlyFee: 6000,
  roomId: 'r-1',
  status: StudentStatus.active,
  createdAt: _ago(300),
  updatedAt: _ago(3),
);

Student _other(int i, String name) => Student(
      id: 's-$i',
      hostelId: roleHostelId,
      fullName: name,
      phone: '900000001$i',
      dateOfJoining: _ago(200),
      monthlyFee: 6000,
      roomId: 'r-1',
      status: StudentStatus.active,
      createdAt: _ago(200),
      updatedAt: _ago(3),
    );

FeeLedgerRow _ledger(String id, String name, double paid) => FeeLedgerRow(
      studentId: id,
      fullName: name,
      phone: '9000000004',
      monthlyFee: 6000,
      amountDue: 6000,
      amountPaid: paid,
      status: paid >= 6000 ? FeeStatus.paid : FeeStatus.unpaid,
      roomNumber: '204',
      bedNumber: 2,
      paidOn: paid > 0 ? _ago(4) : null,
      mode: paid > 0 ? PaymentMode.cash : null,
    );

final _rooms = [
  for (final (i, n) in ['101', '102', '201', '204'].indexed)
    RoomOccupancy(
      roomId: 'r-$i',
      floorId: 'f-${n[0]}',
      floorNumber: int.parse(n[0]),
      roomNumber: n,
      capacity: 3,
      occupied: i == 1 ? 3 : 2,
    ),
];

class _Complaints extends ComplaintsNotifier {
  _Complaints(super.query, this.items);
  final List<Complaint> items;
  @override
  Future<PagedResult<Complaint>> fetchPage(int page) async => _page(items);
}

class _Notices extends NoticesNotifier {
  _Notices(super.hostelId, this.items);
  final List<Notice> items;
  @override
  Future<PagedResult<Notice>> fetchPage(int page) async => _page(items);
}

class _History extends StudentFeeHistoryNotifier {
  _History(super.studentId);
  @override
  bool get holdWhileSignedIn => false;
  @override
  Future<PagedResult<FeePayment>> fetchPage(int page) async => _page([
        for (var m = 1; m <= 2; m++)
          FeePayment(
            id: 'p-$m',
            studentId: _me.id,
            hostelId: roleHostelId,
            periodMonth: toPeriodMonth(DateTime(_now.year, _now.month - m)),
            amountDue: 6000,
            amountPaid: 6000,
            status: FeeStatus.paid,
            paidOn: DateTime(_now.year, _now.month - m, 5),
            mode: PaymentMode.cash,
            createdAt: _ago(30 * m),
            updatedAt: _ago(30 * m),
          ),
      ]);
}

class _Students extends StudentsNotifier {
  _Students(super.query);
  @override
  Future<PagedResult<Student>> fetchPage(int page) async =>
      _page([_me, _other(2, 'Asha Rao'), _other(3, 'Imran Khan'), _other(4, 'Meera Pillai')]);
}

class _Ledger extends FeeLedgerNotifier {
  _Ledger(super.query);
  @override
  Future<PagedResult<FeeLedgerRow>> fetchPage(int page) async =>
      _page([_ledger('s-1', 'Rohan Das', 0), _ledger('s-2', 'Asha Rao', 6000), _ledger('s-3', 'Imran Khan', 0)]);
}

class _Recent extends RecentPaymentsNotifier {
  _Recent(super.hostelId);
  @override
  Future<PagedResult<RecentPayment>> fetchPage(int page) async => _page([
        for (final (i, name) in ['Asha Rao', 'Meera Pillai'].indexed)
          RecentPayment(
            id: 'rp-$i',
            studentId: 's-${i + 2}',
            fullName: name,
            periodMonth: _month,
            amountDue: 6000,
            amountPaid: 6000,
            status: FeeStatus.paid,
            recordedAt: _ago(i),
            roomNumber: '204',
            bedNumber: i + 1,
            paidOn: _ago(i),
            mode: PaymentMode.cash,
            recordedByName: 'Priya Nair',
            recordedByRole: 'warden',
          ),
      ]);
}

class _Tasks extends TasksNotifier {
  _Tasks(super.query, this.items);
  final List<Task> items;
  @override
  Future<PagedResult<Task>> fetchPage(int page) async => _page(items);
}

class _Expenses extends ManagerExpensesNotifier {
  _Expenses(super.query);
  @override
  Future<PagedResult<Expense>> fetchPage(int page) async => _page([
        for (final (i, (c, amount)) in [
          (ExpenseCategory.groceries, 850.0),
          (ExpenseCategory.electricity, 8600.0),
        ].indexed)
          Expense(
            id: 'e-$i',
            hostelId: roleHostelId,
            date: _ago(i),
            category: c,
            amount: amount,
            createdAt: _ago(i),
            updatedAt: _ago(i),
          ),
      ]);
}

class _Revenues extends ManagerRevenuesNotifier {
  _Revenues(super.hostelId);
  @override
  Future<PagedResult<Revenue>> fetchPage(int page) async => _page(const []);
}

Task _task(String id, String title, int due) => Task(
      id: id,
      hostelId: roleHostelId,
      assignedTo: 'u-manager',
      title: title,
      status: TaskStatus.pending,
      dueDate: DateTime(_now.year, _now.month, _now.day + due),
      createdBy: 'u-owner',
      createdAt: _ago(3),
      updatedAt: _ago(3),
    );

/// Every read the four shells make, answered.
// ignore: strict_top_level_inference
roleOverrides(UserRole role, {bool quiet = false}) {
  final hostel = Hostel(
    id: roleHostelId,
    name: 'Sunrise Residency',
    address: '24, 5th Cross, Bengaluru',
    ownerUserId: 'u-owner',
    totalFloors: 3,
    totalRooms: 16,
    bedsPerRoomDefault: 3,
    status: HostelStatus.active,
    createdAt: _ago(400),
    updatedAt: _ago(3),
  );
  final complaints = [
    if (!quiet)
      Complaint(
        id: 'c-1',
        hostelId: roleHostelId,
        studentId: _me.id,
        category: ComplaintCategory.maintenance,
        title: 'Bathroom tap is leaking',
        description: 'The tap near room 204 leaks.',
        status: ComplaintStatus.open,
        createdAt: _ago(1),
        updatedAt: _ago(1),
      ),
  ];
  final notices = [
    Notice(
      id: 'n-1',
      hostelId: roleHostelId,
      authorUserId: 'u-owner',
      title: 'Water tank cleaning on Sunday',
      body: 'No water between 10 am and 1 pm.',
      audience: NoticeAudience.all,
      createdAt: _ago(1),
      updatedAt: _ago(1),
    ),
  ];
  final days = [
    for (var d = 29; d >= 0; d--)
      FinanceDay(
        day: DateTime(_now.year, _now.month, _now.day - d),
        revenue: d % 6 == 0 ? 3200 : 0,
        expense: 900.0 + (d % 4) * 700,
      ),
  ];
  return [
    sessionProvider.overrideWithValue(ApnivaasSession(
      userId: 'u-${role.name}',
      role: role,
      fullName: switch (role) {
        UserRole.owner => 'Anil Rao',
        UserRole.warden => 'Priya Nair',
        UserRole.manager => 'Rahul Mehta',
        _ => 'Rohan Das',
      },
      status: 'active',
      mustChangePassword: false,
      hostelId: roleHostelId,
      phone: '9000000001',
    )),
    currentHostelIdProvider.overrideWithValue(roleHostelId),
    currentPeriodMonthProvider.overrideWithValue(_month),
    workspaceProvider.overrideWithValue(WorkspaceCategory.pgHostel),
    myAvatarPathProvider.overrideWith((ref) async => null),
    emailVerificationServiceProvider.overrideWithValue(FakeVerification()),
    hostelProvider.overrideWith((ref, id) => hostel),
    hostelStatsProvider.overrideWith((ref, q) => roleStats(quiet: quiet)),
    noticesProvider.overrideWith2((id) => _Notices(id, notices)),
    complaintsProvider.overrideWith2((q) => _Complaints(q, complaints)),
    roomOccupancyProvider.overrideWith((ref, id) => _rooms),
    hostelRefundsProvider.overrideWith((ref, q) async => RefundIndex.empty),
    studentsProvider.overrideWith2(_Students.new),
    feeLedgerProvider.overrideWith2(_Ledger.new),
    pendingJoinCountProvider.overrideWith((ref) => quiet ? 0 : 2),
    myStaffHostelsProvider.overrideWith((ref) async => const <StaffHostel>[]),
    // Tenant
    myStudentProvider.overrideWith((ref) async => _me),
    myRentThisMonthProvider.overrideWith((ref) async => _ledger('s-1', 'Rohan Das', quiet ? 6000 : 0)),
    studentFeeHistoryProvider.overrideWith2(_History.new),
    studentRefundsProvider.overrideWith((ref, id) async => RefundIndex.empty),
    myOnlinePaymentsProvider.overrideWith((ref) async => const <OnlinePayment>[]),
    onlineRentProvider.overrideWith((ref) async => true),
    roommatesProvider.overrideWith((ref) async => const [
          Roommate(studentId: 's-2', fullName: 'Asha Rao', phone: '9000000012', bedNumber: 1),
          Roommate(studentId: 's-3', fullName: 'Imran Khan', phone: '9000000013', bedNumber: 3),
        ]),
    myReviewProvider.overrideWith((ref) async => null),
    myCheckoutRequestProvider.overrideWith((ref) async => null),
    weeklyMenuProvider.overrideWith((ref, id) => WeeklyMenu([
          for (final day in MenuDay.values)
            for (final (meal, items) in [
              (Meal.breakfast, 'Idli, sambar, chutney'),
              (Meal.lunch, 'Rice, dal, beans poriyal'),
              (Meal.dinner, 'Chapati, paneer curry'),
            ])
              MenuEntry(
                id: '${day.wire}-${meal.wire}',
                hostelId: roleHostelId,
                day: day,
                meal: meal,
                items: items,
                createdAt: _ago(9),
                updatedAt: _ago(9),
              ),
        ])),
    // Owner
    myHostelsProvider.overrideWith((ref) async => role == UserRole.owner ? [hostel] : const []),
    pendingStaffRequestCountProvider.overrideWith((ref) async => quiet ? 0 : 1),
    ownerCheckoutSummaryProvider.overrideWith((ref) async => CheckoutSummary(
          pending: quiet ? 0 : 1,
          scheduled: 0,
          recent: 0,
          items: [
            if (!quiet)
              CheckoutSummaryItem(
                requestId: 'co-1',
                status: CheckoutStatus.pending,
                fullName: 'Imran Khan',
                hostelName: hostel.name,
                roomNumber: '204',
                preferredDate: DateTime(_now.year, _now.month, _now.day + 6),
              ),
          ],
        )),
    ownerRentSetupProvider.overrideWith((ref, id) async => const OwnerRentSetup(upi: 'owner@bank')),
    ownerOnlineRentProvider.overrideWith((ref, id) async => const <OwnerOnlineRent>[]),
    recentPaymentsProvider.overrideWith2(_Recent.new),
    ownerStaffProvider.overrideWith((ref, id) => const []),
    dailyFinanceProvider.overrideWith((ref, q) async => days),
    // Warden
    visitorsOnSiteProvider.overrideWith((ref, id) => const []),
    checkoutRequestsProvider.overrideWith((ref, id) async => [
          if (!quiet)
            CheckoutRequestRow(
              requestId: 'co-1',
              studentId: 's-3',
              fullName: 'Imran Khan',
              status: CheckoutStatus.pending,
              preferredDate: DateTime(_now.year, _now.month, _now.day + 6),
            ),
        ]),
    rentlessResidentsProvider.overrideWith((ref) async => [
          if (!quiet)
            const RentlessResident(studentId: 's-9', hostelId: roleHostelId, fullName: 'Dev Shah'),
        ]),
    // Manager
    taskLoadProvider.overrideWith((ref, id) => TaskLoad(open: quiet ? 0 : 2, overdue: quiet ? 0 : 1)),
    tasksProvider.overrideWith2((q) => _Tasks(q, [
          if (!quiet) ...[
            _task('t-1', 'Call the plumber for the second floor', -1),
            _task('t-2', 'Check the kitchen stock', 2),
          ],
        ])),
    staffNamesProvider.overrideWith((ref, id) async => const {'u-owner': 'Anil Rao'}),
    managerFinanceProvider.overrideWith((ref, id) => FinanceWindow(
          days: days,
          monthStart: DateTime(_now.year, _now.month),
          trendStart: DateTime(_now.year, _now.month, _now.day - 13),
          today: DateTime(_now.year, _now.month, _now.day),
        )),
    managerExpensesProvider.overrideWith2(_Expenses.new),
    managerRevenuesProvider.overrideWith2(_Revenues.new),
  ];
}
