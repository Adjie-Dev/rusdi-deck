use windows::Win32::{
    Foundation::POINT,
    UI::{
        Input::KeyboardAndMouse::{
            INPUT, INPUT_0, INPUT_MOUSE, MOUSE_EVENT_FLAGS, MOUSEEVENTF_HWHEEL,
            MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP,
            MOUSEEVENTF_MOVE, MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_WHEEL,
            MOUSEINPUT, SendInput,
        },
        WindowsAndMessaging::{GetCursorPos, SetCursorPos},
    },
};

const NOTCH: i32 = 120;

pub fn act(what: &str, x: i32, y: i32) -> Result<(), String> {
    let all = match what {
        "move" => return unsafe { SetCursorPos(x, y) }.map_err(|e| e.message()),
        "left" => vec![(MOUSEEVENTF_LEFTDOWN, 0, 0, 0), (MOUSEEVENTF_LEFTUP, 0, 0, 0)],
        "double" => [(MOUSEEVENTF_LEFTDOWN, 0, 0, 0), (MOUSEEVENTF_LEFTUP, 0, 0, 0)].repeat(2),
        "right" => vec![(MOUSEEVENTF_RIGHTDOWN, 0, 0, 0), (MOUSEEVENTF_RIGHTUP, 0, 0, 0)],
        "middle" => vec![(MOUSEEVENTF_MIDDLEDOWN, 0, 0, 0), (MOUSEEVENTF_MIDDLEUP, 0, 0, 0)],
        "by" => vec![(MOUSEEVENTF_MOVE, x, y, 0)],
        // Angka positif berarti ke bawah dan ke kanan, sama seperti letaknya di layar.
        "scroll" => [(MOUSEEVENTF_WHEEL, 0, 0, -y), (MOUSEEVENTF_HWHEEL, 0, 0, x)]
            .into_iter()
            .filter(|(.., turn)| *turn != 0)
            .collect(),
        other => return Err(format!("pilihan '{other}' tidak dikenal")),
    };
    let inputs: Vec<_> =
        all.into_iter().map(|(flags, dx, dy, turn)| input(flags, dx, dy, turn)).collect();
    let sent = unsafe { SendInput(&inputs, size_of::<INPUT>() as i32) };
    if sent as usize == inputs.len() {
        Ok(())
    } else {
        Err("Windows menolak; jendela yang aktif mungkin berjalan sebagai administrator".into())
    }
}

fn input(flags: MOUSE_EVENT_FLAGS, dx: i32, dy: i32, turn: i32) -> INPUT {
    let data = (turn.clamp(-100, 100) * NOTCH) as u32;
    let mi = MOUSEINPUT { dx, dy, mouseData: data, dwFlags: flags, ..Default::default() };
    INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi } }
}

pub fn place() -> Option<(i32, i32)> {
    let mut at = POINT::default();
    unsafe { GetCursorPos(&mut at) }.ok().map(|()| (at.x, at.y))
}

#[cfg(test)]
mod tests {
    #[test]
    fn letak_mouse_terbaca() {
        assert!(super::place().is_some());
        assert!(super::act("putar", 0, 0).is_err());
    }
}
