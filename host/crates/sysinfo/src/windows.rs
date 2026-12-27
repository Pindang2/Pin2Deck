use std::collections::BTreeMap;
use std::ptr::{null, null_mut};
use std::time::Instant;

use serde_json::{Map, Value, json};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    FreeMibTable, GetIfTable2, IF_TYPE_ETHERNET_CSMACD, IF_TYPE_IEEE80211, MIB_IF_TABLE2,
};
use windows_sys::Win32::NetworkManagement::Ndis::IfOperStatusUp;
use windows_sys::Win32::Storage::FileSystem::{
    GetDiskFreeSpaceExW, GetDriveTypeW, GetLogicalDrives,
};
use windows_sys::Win32::System::Performance::*;
use windows_sys::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
use windows_sys::Win32::System::WindowsProgramming::DRIVE_FIXED;

const PDH_FMT_NOCAP100: u32 = 0x0000_8000;

#[derive(Default)]
pub struct Sampler {
    counters: Option<Counters>,
    previous_network: Option<(Instant, BTreeMap<u32, NetworkCounters>)>,
}

impl Sampler {
    pub fn sample(&mut self) -> Map<String, Value> {
        let disks = local_disks();
        let mut state = Map::new();
        let counters = self.counters.take().or_else(Counters::new);
        if let Some(mut counters) = counters {
            counters.collect(&disks);
            insert_number(
                &mut state,
                "cpuPercent",
                read_counter(counters.cpu).map(percent),
            );
            let clock = read_counter(counters.frequency).filter(|freq| *freq > 0.0);
            let speed = read_counter(counters.performance).filter(|speed| *speed > 0.0);
            let clock = clock.map(|base| speed.map_or(base, |speed| base * speed / 100.0));
            insert_number(&mut state, "cpuClockMhz", clock.map(f64::round));
            insert_number(&mut state, "gpuPercent", gpu_usage(counters.gpu));
            self.counters = Some(counters);
        }
        if let Some((used, total)) = memory_capacity() {
            state.insert("memoryUsedBytes".into(), json!(used));
            state.insert("memoryTotalBytes".into(), json!(total));
            insert_number(
                &mut state,
                "memoryPercent",
                Some(percent(100.0 * used as f64 / total as f64)),
            );
        }
        state.insert("disks".into(), Value::Array(disks.into_iter().map(|disk| {
            let active = self.counters.as_ref().and_then(|counters| counters.disks.get(&disk.letter))
                .and_then(|counter| read_counter(*counter)).map(|idle| percent(100.0 - idle));
            json!({"name": format!("{}:", disk.letter), "usedBytes": disk.used, "totalBytes": disk.total, "activePercent": active})
        }).collect()));
        self.network(&mut state);
        state
    }

    fn network(&mut self, state: &mut Map<String, Value>) {
        let Some(interfaces) = network_counters() else {
            return;
        };
        let now = Instant::now();
        if let Some((previous_time, previous)) = &self.previous_network {
            let elapsed = now.duration_since(*previous_time).as_secs_f64();
            if elapsed > 0.0 {
                let rates = interfaces
                    .iter()
                    .filter_map(|(index, counters)| {
                        let last = previous.get(index)?;
                        let receive = (counters.received.checked_sub(last.received)? as f64
                            / elapsed)
                            .round() as u64;
                        let send =
                            (counters.sent.checked_sub(last.sent)? as f64 / elapsed).round() as u64;
                        Some((counters, receive, send))
                    })
                    .collect::<Vec<_>>();
                let (receive, send) =
                    rates
                        .iter()
                        .fold((0u64, 0u64), |(rx, tx), (_, receive, send)| {
                            (rx.saturating_add(*receive), tx.saturating_add(*send))
                        });
                state.insert("networkRxBytesPerSecond".into(), json!(receive));
                state.insert("networkTxBytesPerSecond".into(), json!(send));
                state.insert("interfaces".into(), Value::Array(rates.into_iter().map(|(item, receive, send)| {
                    json!({"name": item.name, "rxBytesPerSecond": receive, "txBytesPerSecond": send})
                }).collect()));
            }
        }
        self.previous_network = Some((now, interfaces));
    }
}

struct Counters {
    query: PDH_HQUERY,
    cpu: PDH_HCOUNTER,
    frequency: PDH_HCOUNTER,
    performance: PDH_HCOUNTER,
    gpu: PDH_HCOUNTER,
    disks: BTreeMap<char, PDH_HCOUNTER>,
}

impl Counters {
    fn new() -> Option<Self> {
        let mut query = null_mut();
        if unsafe { PdhOpenQueryW(null(), 0, &mut query) } != 0 {
            return None;
        }
        Some(Self {
            query,
            cpu: add_counter(query, r"\Processor Information(_Total)\% Processor Time"),
            frequency: add_counter(query, r"\Processor Information(_Total)\Processor Frequency"),
            performance: add_counter(
                query,
                r"\Processor Information(_Total)\% Processor Performance",
            ),
            gpu: add_counter(query, r"\GPU Engine(*)\Utilization Percentage"),
            disks: BTreeMap::new(),
        })
    }

    fn collect(&mut self, volumes: &[DiskCapacity]) {
        self.disks.retain(|letter, counter| {
            if volumes.iter().any(|volume| volume.letter == *letter) {
                return true;
            }
            if !counter.is_null() {
                unsafe { PdhRemoveCounter(*counter) };
            }
            false
        });
        for volume in volumes {
            self.disks.entry(volume.letter).or_insert_with(|| {
                add_counter(
                    self.query,
                    &format!(r"\LogicalDisk({}:)\% Idle Time", volume.letter),
                )
            });
        }
        unsafe { PdhCollectQueryData(self.query) };
    }
}

impl Drop for Counters {
    fn drop(&mut self) {
        unsafe { PdhCloseQuery(self.query) };
    }
}

fn add_counter(query: PDH_HQUERY, name: &str) -> PDH_HCOUNTER {
    let name: Vec<u16> = name.encode_utf16().chain([0]).collect();
    let mut counter = null_mut();
    if unsafe { PdhAddEnglishCounterW(query, name.as_ptr(), 0, &mut counter) } == 0 {
        counter
    } else {
        null_mut()
    }
}

fn read_counter(counter: PDH_HCOUNTER) -> Option<f64> {
    if counter.is_null() {
        return None;
    }
    let mut value = PDH_FMT_COUNTERVALUE::default();
    let status = unsafe {
        PdhGetFormattedCounterValue(
            counter,
            PDH_FMT_DOUBLE | PDH_FMT_NOCAP100,
            null_mut(),
            &mut value,
        )
    };
    (status == 0).then(|| counter_value(&value)).flatten()
}

fn counter_value(value: &PDH_FMT_COUNTERVALUE) -> Option<f64> {
    if !matches!(value.CStatus, PDH_CSTATUS_VALID_DATA | PDH_CSTATUS_NEW_DATA) {
        return None;
    }
    // Both callers request PDH_FMT_DOUBLE.
    let number = unsafe { value.Anonymous.doubleValue };
    number.is_finite().then_some(number)
}

fn gpu_usage(counter: PDH_HCOUNTER) -> Option<f64> {
    if counter.is_null() {
        return None;
    }
    let format = PDH_FMT_DOUBLE | PDH_FMT_NOCAP100;
    let (mut bytes, mut count) = (0, 0);
    if unsafe { PdhGetFormattedCounterArrayW(counter, format, &mut bytes, &mut count, null_mut()) }
        != PDH_MORE_DATA
        || bytes > 2 * 1024 * 1024
    {
        return None;
    }
    let mut items = vec![
        PDH_FMT_COUNTERVALUE_ITEM_W::default();
        (bytes as usize).div_ceil(size_of::<PDH_FMT_COUNTERVALUE_ITEM_W>())
    ];
    if unsafe {
        PdhGetFormattedCounterArrayW(counter, format, &mut bytes, &mut count, items.as_mut_ptr())
    } != 0
    {
        return None;
    }
    let mut engines = BTreeMap::<String, f64>::new();
    for item in items.get(..count as usize)? {
        let Some(value) = counter_value(&item.FmtValue) else {
            continue;
        };
        // PDH writes the UTF-16 names into the same buffer as the array.
        let Some(name) = counter_name(&items, item.szName) else {
            continue;
        };
        if let Some((_, engine)) = name.split_once("_luid_") {
            *engines.entry(engine.to_string()).or_default() += value;
        }
    }
    engines.into_values().reduce(f64::max).map(percent)
}

fn counter_name(items: &[PDH_FMT_COUNTERVALUE_ITEM_W], name: *const u16) -> Option<String> {
    let base = items.as_ptr() as usize;
    let length = std::mem::size_of_val(items);
    let offset = (name as usize).checked_sub(base)?;
    if offset >= length || !offset.is_multiple_of(size_of::<u16>()) {
        return None;
    }
    // The pointer comes from PDH. Bound the search to the allocated storage.
    let limit = (length - offset) / size_of::<u16>();
    let length = (0..limit).find(|&index| unsafe { *name.add(index) == 0 })?;
    let name = unsafe { std::slice::from_raw_parts(name, length) };
    Some(String::from_utf16_lossy(name))
}

struct DiskCapacity {
    letter: char,
    used: u64,
    total: u64,
}

fn local_disks() -> Vec<DiskCapacity> {
    let drives = unsafe { GetLogicalDrives() };
    (b'A'..=b'Z')
        .filter(|letter| drives & (1 << (*letter - b'A')) != 0)
        .filter_map(|letter| {
            let root = [u16::from(letter), b':' as u16, b'\\' as u16, 0];
            if unsafe { GetDriveTypeW(root.as_ptr()) } != DRIVE_FIXED {
                return None;
            }
            let (mut free, mut total) = (0, 0);
            let success =
                unsafe { GetDiskFreeSpaceExW(root.as_ptr(), null_mut(), &mut total, &mut free) };
            (success != 0 && total != 0).then_some(DiskCapacity {
                letter: char::from(letter),
                used: total.saturating_sub(free),
                total,
            })
        })
        .collect()
}

fn memory_capacity() -> Option<(u64, u64)> {
    let mut memory = MEMORYSTATUSEX {
        dwLength: size_of::<MEMORYSTATUSEX>() as u32,
        ..Default::default()
    };
    (unsafe { GlobalMemoryStatusEx(&mut memory) } != 0 && memory.ullTotalPhys != 0).then(|| {
        (
            memory.ullTotalPhys.saturating_sub(memory.ullAvailPhys),
            memory.ullTotalPhys,
        )
    })
}

struct NetworkCounters {
    name: String,
    received: u64,
    sent: u64,
}

fn network_counters() -> Option<BTreeMap<u32, NetworkCounters>> {
    let mut table: *mut MIB_IF_TABLE2 = null_mut();
    if unsafe { GetIfTable2(&mut table) } != 0 || table.is_null() {
        return None;
    }
    // GetIfTable2 returns NumEntries rows starting at Table, including padding.
    let rows = unsafe {
        std::slice::from_raw_parts((*table).Table.as_ptr(), (*table).NumEntries as usize)
    };
    let counters = rows
        .iter()
        .filter(|row| {
            row.OperStatus == IfOperStatusUp
                && matches!(row.Type, IF_TYPE_ETHERNET_CSMACD | IF_TYPE_IEEE80211)
                && row.InterfaceAndOperStatusFlags._bitfield & 1 != 0
        })
        .map(|row| {
            let end = row
                .Alias
                .iter()
                .position(|&unit| unit == 0)
                .unwrap_or(row.Alias.len());
            (
                row.InterfaceIndex,
                NetworkCounters {
                    name: String::from_utf16_lossy(&row.Alias[..end]),
                    received: row.InOctets,
                    sent: row.OutOctets,
                },
            )
        })
        .collect();
    unsafe { FreeMibTable(table.cast()) };
    Some(counters)
}

fn insert_number(state: &mut Map<String, Value>, key: &str, value: Option<f64>) {
    if let Some(value) = value {
        state.insert(key.into(), json!(value));
    }
}

fn percent(value: f64) -> f64 {
    (value.clamp(0.0, 100.0) * 10.0).round() / 10.0
}
