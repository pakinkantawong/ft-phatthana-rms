// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   รายการที่รอผู้จัดการตัดสิน: คำขอเปลี่ยนสินค้า ผลตรวจนับ และเคลมผู้ขาย
// │ ■ ใครใช้
// │   ผู้จัดการเท่านั้น
// └────────────────────────────────────────────────────────────

// The manager's list of things waiting for a decision: exchanges, counts, supplier claims.
part of '../operations.dart';

// ▸ ApprovalsPage เป็น StatelessWidget เพราะหน้านี้ไม่เก็บค่าเอง: ข้อมูลแต่ละแท็บโหลดและเก็บโดย widget Loader ที่อยู่ข้างใน
class ApprovalsPage extends StatelessWidget {
  const ApprovalsPage({super.key, required this.store});
  // ▸ store = ตัวกลางเรียก API ของแอป
  final PosStore store;
  // ▸ ส่งคำตัดสิน (อนุมัติ/ไม่อนุมัติ) แล้วโหลดรายการใหม่
  // ▸ ↳ รับ: เส้นทาง API, reason = true จะถามเหตุผลก่อน (ใช้กับไม่อนุมัติ), done = สิ่งที่ทำเมื่อสำเร็จ
  Future<void> decide(
    BuildContext context,
    String path, {
    bool reason = false,
    required VoidCallback done,
  }) async {
    // ▸ body = ข้อมูลที่จะส่งไปกับคำสั่ง (ว่าง หรือมีเหตุผลที่ไม่อนุมัติ)
    Json body = {};
    if (reason) {
      final r = await askReason(
        context,
        'เหตุผลที่ไม่อนุมัติ',
        action: 'ไม่อนุมัติ',
      );
      if (r == null) return;
      body = {'reason': r};
    }
    try {
      await store.command(path, body);
      done();
    } catch (e) {
      if (context.mounted) toast(context, e);
    }
  }

  // ▸ DefaultTabController ผูกแถบแท็บกับเนื้อหาแท็บให้ทำงานคู่กันโดยไม่ต้องเขียนตัวควบคุมเอง
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    // ▸ PageFrame = โครงหน้ามาตรฐานของแอป ใช้แทน Scaffold
    child: PageFrame(
      title: 'รออนุมัติ',
      store: store,
      child: Column(
        children: [
          // The tabs keep the size of their text and scroll sideways when they
          // do not fit (large text); they are never shrunk to fit.
          const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            labelPadding: EdgeInsets.symmetric(horizontal: 14),
            tabs: [
              Tab(text: 'เปลี่ยนสินค้า'),
              Tab(text: 'ตรวจนับ'),
              Tab(text: 'เคลมผู้ขาย'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                // ▸ Loader<List<Json>> = widget ของแอปที่โหลดข้อมูล แสดงสถานะกำลังโหลด/ผิดพลาด และให้ฟังก์ชัน reload กลับมา
                Loader<List<Json>>(
                  watch: store,
                  load: () => store.exchanges(status: 'pending'),
                  builder: (context, list, reload) => ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (list.isEmpty)
                        const EmptyState(
                          'ไม่มีคำขอรออนุมัติ',
                          'คำขอเปลี่ยนสินค้าจะแสดงที่นี่',
                          icon: Icons.check,
                        ),
                      for (final x in list)
                        ExchangeTile(
                          x,
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ExchangeDetailPage(
                                  store: store,
                                  id: '${x['id']}',
                                ),
                              ),
                            );
                            reload();
                          },
                          trailing: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => decide(
                                    context,
                                    '/api/exchanges/${x['id']}/reject',
                                    reason: true,
                                    done: reload,
                                  ),
                                  child: const Text('ไม่อนุมัติ'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton(
                                  key: Key('approve-${x['document']}'),
                                  onPressed: () => decide(
                                    context,
                                    '/api/exchanges/${x['id']}/approve',
                                    done: reload,
                                  ),
                                  child: const Text('อนุมัติ'),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                Loader<List<Json>>(
                  watch: store,
                  load: () => store.counts(status: 'submitted'),
                  builder: (context, list, reload) => ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (list.isEmpty)
                        const EmptyState(
                          'ไม่มีผลนับรออนุมัติ',
                          'ผลตรวจนับที่ส่งแล้วจะแสดงที่นี่',
                          icon: Icons.check,
                        ),
                      for (final k in list)
                        Card(
                          child: ListTile(
                            title: Text(
                              '${k['number']} · ${place(k['location'])}',
                            ),
                            subtitle: Text(
                              '${k['created_name']} · ไม่ตรง ${(k['items'] as List).where((i) => i['counted'] != i['system']).length} รายการ\n'
                              '${countDiscrepancy(k['items'] as List)}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      CountPage(store: store, count: k),
                                ),
                              );
                              reload();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                Loader<List<Json>>(
                  watch: store,
                  load: () async =>
                      (await store.claims(open: true))
                          .where((k) => k['status'] == 'REQUESTED')
                          .toList(),
                  builder: (context, list, reload) => ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (list.isEmpty)
                        const EmptyState(
                          'ไม่มีคำขอเคลมรออนุมัติ',
                          'คำขอส่งของคืนผู้ขายจะแสดงที่นี่',
                          icon: Icons.check,
                        ),
                      for (final k in list)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: ClaimTile(
                            k,
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      ClaimPage(store: store, id: '${k['id']}'),
                                ),
                              );
                              reload();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------- Activity
