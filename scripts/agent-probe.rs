fn probe_tick_case(cx: &mut TestAppContext, n: usize) -> Duration {
    let browser = Browser::open(cx);
    for i in 0..n {
        let mut row = download(i);
        row.state = DownloadState::Finished;
        browser.host.dispatch(Action::UpsertDownload {
            download: Box::new(row),
        });
    }
    let mut active = download(n);
    active.state = DownloadState::Downloading;
    active.total = 1e9;
    let mut samples = Vec::new();
    for tick in 0..400 {
        active.received = f64::from(tick);
        browser.host.dispatch(Action::UpsertDownload {
            download: Box::new(active.clone()),
        });
        let state = browser.host.store().snapshot();
        let at = Instant::now();
        let shown = crate::pages::downloads::shown_downloads(&state, &browser.window);
        samples.push(at.elapsed());
        assert_eq!(shown.items.len(), n + 1);
    }
    samples.sort();
    samples[samples.len() / 2]
}

#[gpui::test]
#[ignore]
fn list_perf_probe_one(cx: &mut TestAppContext) {
    let cost = probe_tick_case(cx, 1_000);
    report("probe-one", 1_000, cost);
}

#[gpui::test]
#[ignore]
fn list_perf_probe_two(cx: &mut TestAppContext) {
    for n in [10, 1_000] {
        let cost = probe_tick_case(cx, n);
        report("probe-two", n, cost);
    }
}
