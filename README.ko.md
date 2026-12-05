# airdrop-folder

**Mac에서 AirDrop으로 받은 파일이 저장되는 폴더를 고릅니다.**

[English](README.md) · **한국어**

macOS에는 AirDrop으로 받은 파일의 저장 위치를 바꾸는 설정이 없습니다. 받은 파일은 항상 다운로드 폴더로
들어갑니다. 그래서 보통은 폴더 액션이나 앱으로, 파일이 들어온 직후에 다른 폴더로 옮기는 방법을 씁니다.
`airdrop-folder`는 파일이 처음부터 원하는 폴더로 들어오게 바꿉니다.

- 명령 하나로 설정하고, 명령 하나로 되돌립니다.
- `sudo`를 쓰지 않고, 시스템 무결성 보호(SIP)를 건드리지 않으며, 계속 떠 있는 프로그램을 설치하지 않습니다.
- 원래 다운로드 폴더는 지우지 않고 그대로 보관합니다.

```console
$ ./airdrop-folder set icloud
AirDrop files, and everything else that is saved into Downloads, will arrive in:
  ~/Library/Mobile Documents/com~apple~CloudDocs/Downloads

  - rename ~/Downloads to ~/Downloads (original) (what is in it stays in it)
  - make ~/Downloads a link to ~/Library/Mobile Documents/com~apple~CloudDocs/Downloads
  - restart the sharing service, so that AirDrop notices

Go on? [y/N]
```

스크립트가 내는 안내문은 영어입니다.

## 사용법

터미널을 열고(홈 폴더에서 시작합니다) 스크립트(셸 파일 하나)를 받아서 실행합니다.

```bash
curl -fsSLO https://github.com/hyungchulc/airdrop-folder/releases/latest/download/airdrop-folder
chmod +x airdrop-folder
./airdrop-folder
```

인자 없이 실행하면 어느 폴더로 할지 묻습니다. iCloud Drive의 다운로드 폴더를 고르거나, 원하는 폴더의 경로를
입력하거나 Finder에서 폴더를 터미널 창으로 끌어다 놓으면 됩니다. 다운로드 폴더에 파일이 있으면 그것도 새 폴더로
옮길지 묻습니다. 폴더를 직접 지정할 수도 있습니다.

```bash
./airdrop-folder set icloud               # iCloud Drive > 다운로드
./airdrop-folder set ~/Documents/Inbox    # 아무 폴더나. 없으면 만듭니다
./airdrop-folder status                   # 지금 어디로 저장되는지, AirDrop에 반영됐는지
./airdrop-folder restore                  # ~/Downloads를 원래의 일반 폴더로 되돌리기
```

| 옵션 | 쓰는 곳 | 하는 일 |
| --- | --- | --- |
| `--dry-run` | `set`, `restore` | 어떤 단계를 밟을지만 보여 주고 아무것도 바꾸지 않습니다. |
| `--yes` | `set`, `restore` | 바꾸기 전에 묻지 않습니다. |
| `--move` | `set` | 지금 다운로드 폴더에 있는 것도 새 폴더로 옮깁니다. 새 폴더에 있는 것은 덮어쓰지 않고, 옮기지 못한 것은 `Downloads (original)`에 남습니다. 전부 옮겨졌으면 비워진 `Downloads (original)`은 지웁니다. |
| `--ignore-folder-actions` | `set` | 다운로드 폴더에 폴더 액션이 붙어 있어도 계속합니다(아래 참고). |

macOS가 터미널의 다운로드 폴더 또는 iCloud Drive 접근을 허용할지 물을 수 있습니다. 폴더 이름을 바꾸거나 새
폴더를 만들려면 필요한 권한입니다.

## 실행 전에: AirDrop만이 아니라 다운로드 전체가 옮겨집니다

AirDrop에는 전용 폴더가 없고, 다운로드 폴더에 저장합니다. 그래서 손댈 수 있는 곳은 다운로드 폴더 자체뿐입니다.
`set`을 하고 나면 `~/Downloads`에 저장되는 모든 것이 고른 폴더로 들어옵니다. AirDrop 파일뿐 아니라 브라우저
다운로드처럼 원래 다운로드 폴더를 쓰던 것 전부입니다. AirDrop은 이 폴더, 다운로드는 저 폴더로 나누고 싶다면
이 도구로는 안 되고, 제가 아는 한 지원되는 방법이 없습니다.

여기서 따라오는 점이 몇 가지 있습니다.

- Finder 사이드바와 Dock은 예전 폴더를 계속 보여 줄 수 있습니다. 새 폴더를 끌어다 놓으세요.
- "다운로드 폴더" 사용을 허용받았던 앱이 다시 묻거나, 저장 대화상자에서 폴더를 직접 고르게 할 수 있습니다.
- iCloud Drive를 고르면 다운로드한 파일이 업로드되고 iCloud 저장 공간을 차지합니다.
- 다른 디스크의 폴더를 고르면 그 디스크가 연결되지 않은 동안에는 AirDrop과 다운로드가 갈 곳이 없습니다.
  폴더가 다른 디스크에 있으면 스크립트가 알려 줍니다. 이 경우는 제가 시험해 보지 않았습니다.

## 하는 일, 단계별로

`set`:

1. `~/Downloads`의 이름을 `~/Downloads (original)`로 바꿉니다. 안에 있던 파일은 그대로 있습니다.
2. `~/Downloads`를 고른 폴더로 가는 심볼릭 링크로 만듭니다.
3. 내 계정의 공유 서비스(`sharingd`)를 다시 시작하고 PID와 시작 시간이 바뀌었는지 검증합니다.
   AirDrop과 Handoff가 잠깐 멈출 수 있습니다. 없거나 오래되었거나 조회할 수 없는 프로세스를 성공으로 표시하지 않습니다.
   서비스가 시작한 지 10초쯤이 안 됐으면 먼저 그만큼 기다립니다. macOS는 그렇게 일찍 멈춘 서비스를 한동안 다시
   띄우지 않기 때문입니다.
4. 재시작을 검증한 뒤, `--move`를 붙였을 때만 원래 파일을 옮깁니다. 재시작 실패 시 원본 파일과 복구 기록을
   남기고 종료 코드 1을 반환합니다.

`restore`는 링크를 지우고 `Downloads (original)`의 이름을 되돌린 다음 공유 서비스를 다시 시작합니다. 그사이
들어온 파일은 골랐던 폴더에 그대로 남습니다. `--move`를 쓴 뒤라면 되돌릴 원래 폴더가 없을 수 있습니다. 그때
`restore`는 빈 다운로드 폴더를 만들고, 파일은 옮겨진 곳에 그대로 둡니다.

무엇을 바꿨는지 적은 작은 기록 하나를 `~/Library/Application Support/airdrop-folder/`에 두고, `restore`의
재시작 검증까지 성공한 뒤 지웁니다. 이 기록은 폴더나 링크를 바꾸기 전에 먼저 쓰기 때문에, 실행이 중간에 끊겼거나 링크를 손으로 지운 뒤에도
`restore`가 원래 폴더를 찾습니다. macOS는 다운로드 폴더가 삭제되지 않도록 접근 제어 항목 하나를 걸어 두는데,
스크립트는 폴더 이름을 바꾸려고 그 항목을 떼었다가 `restore` 때 다시 붙입니다.

덮어쓰지 않는 이동을 사용하고, 이름이 충돌하는 폴더끼리 합치지 않습니다. 일부만 이동됐다면 종료 코드 1과
미완료 안내를 내고 남은 원본을 보관합니다. 충돌을 해결한 뒤 같은 대상에 `set FOLDER --move`를 다시 실행하면
기록된 원본에서 이동을 재개합니다. 복사 실패로 대상에 일부만 복사된 파일이 남을 수 있으므로 양쪽을 확인하세요.

변경 명령은 한 번에 하나만 실행됩니다. 처리할 수 있는 중단 신호에서는 복구 기록을 보존하고 실행 잠금을
해제합니다. 전원 종료, `SIGKILL`, 셸의 경쟁 구간 및 다른 디스크로의 복사 한계는 [0.1.2 설명](docs/NOTES-0.1.2.md)에 구분했습니다.
프로세스 재시작 검증은 AirDrop 수신 검증과 다르므로 실제 파일 전송으로 도착 위치를 확인하세요.

## 왜 되는지, 그리고 링크만 걸면 왜 안 되는 것처럼 보이는지

macOS 27.3에서 AirDrop의 수신 쪽은 시스템에 사용자의 다운로드 디렉터리를 묻고, 그 폴더의 실제 경로를 얻은
다음 거기에 쓸 수 있게 됩니다(Sharing 프레임워크의 `SFAirDropDownloadsURL`). 이 과정에서 읽는 설정값이 없어서
숨은 `defaults write`도 없습니다. 하지만 링크는 따라갑니다. 링크가 된 `~/Downloads`의 실제 경로는 링크가
가리키는 폴더이기 때문입니다.

이 조회는 공유 서비스가 시작될 때 일어나고, 그때 찾은 폴더가 서비스가 떠 있는 동안 쓸 수 있는 폴더입니다.
그래서 서비스가 떠 있는 중에 만든 링크는, 제가 확인한 범위에서는 서비스가 다시 시작될 때까지 반영되지 않고,
그사이 받은 파일은 `/private/tmp`에 남을 수 있습니다. [새로 로그인하기 전까지 파일이 계속 `/private/tmp`로
들어갔다는 보고][tidbits]와도 맞습니다. 그래서 스크립트가 직접 서비스를 다시 시작하고, 링크를 만들기 전부터
서비스가 떠 있었다면 `status`가 알려 줍니다.

다운로드 폴더를 다른 곳으로 링크하는 방법 자체는 새롭지 않습니다. 예를 들어
[다운로드를 iCloud Drive에 두는 이 안내][rittner]는 원래 폴더를 `sudo rm -rf`로 지웁니다. 이 스크립트가
더하는 것은 서비스 다시 시작, 원래 폴더 보관, 사전 점검, 되돌리기입니다.

[tidbits]: https://talk.tidbits.com/t/airdrop-private-tmp-instead-of-downloads/30119
[rittner]: https://wolfgangrittner.dev/mac-os-downloads-in-icloud-drive/

## 폴더 액션

이미 다운로드 폴더에 폴더 액션을 붙여서 AirDrop 파일을 옮기고 있다면 먼저 그 액션을 지우세요. 바꾼 뒤에는
그 액션이 새 폴더 자체에 붙게 되고, "다운로드"에서 파일을 옮겨 내는 액션이라면 파일을 자기 자신 위로 옮길 수
있습니다. `set`은 다운로드 폴더에 폴더 액션이 있으면 멈추고 지우는 방법을 알려 줍니다. 그 액션은 이제 필요
없습니다. 파일이 처음부터 원하는 폴더로 들어옵니다.

## 확인된 것

표의 AirDrop 전송은 0.1.0으로 확인한 것입니다. 0.1.2는 같은 Mac에서 전체 테스트, 공유 서비스의 실제 재시작,
실제 계정에서의 `restore`와 `set icloud`까지 돌렸고, AirDrop 파일을 다시 보내 보지는 않았습니다. 0.1.2에서
확인한 것과 못 한 것은 [0.1.2 설명](docs/NOTES-0.1.2.md)에 정리했습니다.

| macOS | Mac | 폴더 | 결과 |
| --- | --- | --- | --- |
| 27.3 | Apple Silicon | iCloud Drive > 다운로드 | AirDrop 파일이 그 폴더로 들어옴 |

아직 Mac 한 대이고, 다른 분의 보고는 아직 없습니다. 시스템 무결성 보호(SIP)가 막는 것을 쓰는 단계는 없지만,
다른 Mac에서 확인되기 전까지는 처음 받아 보는 파일을 시험으로 생각하세요. 파일이 안 들어오면 `restore`로
되돌리면 됩니다.

스크립트가 하는 단계는 GitHub의 macOS 머신에서 도는 테스트로 확인합니다. 가짜 홈 폴더를 대상으로 한 점검들과,
그 머신의 실제(보호가 걸린) 다운로드 폴더를 바꿨다 되돌리는 실행 한 번입니다(작성 시점 macOS 26.7).
그 머신들은 AirDrop을 받을 수 없어서, 내 macOS 버전에서 AirDrop이 링크를 따라가는지는 실제로 파일을 받아
봐야 알 수 있습니다.

써 보셨다면 macOS 버전, 어떤 폴더였는지, 파일이 들어왔는지를 적어서
[이슈](https://github.com/hyungchulc/airdrop-folder/issues)로 알려 주세요. 됐다는 답도 안 됐다는 답도 도움이
되고, 위 표가 그렇게 채워집니다.

## 파일이 안 들어오면

1. `./airdrop-folder status`를 실행하세요. 어디로 저장되는지, 바꾼 뒤에 공유 서비스가 다시 시작됐는지 알려
   줍니다. `./airdrop-folder restart`로 다시 시작할 수 있습니다.
2. `/private/tmp`를 보세요. macOS가 제자리에 놓지 못한 AirDrop 파일을 남겨 두는 곳입니다.
3. `./airdrop-folder restore`로 `~/Downloads`를 원래의 일반 폴더로 되돌립니다.

## 테스트

```bash
bash tests/run.sh
```

먼저 Linux 또는 macOS에서 재시작, 파일 안전성, 명령 복구 회귀 테스트를 실행합니다. 프로세스 명령을 모의
구현하므로 실제 서비스를 종료하지 않습니다. macOS에서는 이어서 기존의 임시 홈 폴더 및 ACL 테스트를 실행합니다.
`AIRDROP_FOLDER_SKIP_RESTART=1`은 이 기존 파일시스템 테스트에만 남겨 두었고, 다른 운영체제에서는 이 부분을
명시적으로 건너뜁니다. 각 테스트는 `bash tests/restart.sh`, `bash tests/move.sh`, `bash tests/recovery.sh`로도 실행할 수 있습니다.

GitHub workflow는 같은 테스트를 macOS 머신에서 돌린 다음, 그 머신의 실제 다운로드 폴더를 바꿨다 되돌리고 공유
서비스도 실제로 다시 시작합니다. AirDrop을 받을 수는 없습니다.

## 라이선스

[MIT](LICENSE)
