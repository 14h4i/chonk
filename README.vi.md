# Chonk

**Boxes go. Cats stay.**

[English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img src="docs/images/overview-light.png" alt="Màn Overview của Chonk: bốn con mèo ngồi trong bốn thùng giấy">
</picture>

Chonk là app miễn phí, mã nguồn mở, giúp dọn dẹp và theo dõi máy Mac. Rác nằm trong bốn thùng giấy, mỗi thùng có một con mèo ngồi: rác càng nhiều thì hộp càng to, mèo càng béo. Dọn xong, hộp xẹp xuống còn mèo vẫn ở đó.

App viết bằng Swift, không dùng WebView hay thư viện bên thứ ba. Giao diện trong app là tiếng Anh.

> **Bản beta.** Mặc định Chonk chỉ chuyển file vào Trash, nhưng bạn vẫn nên xem lại danh sách trước khi dọn và có bản sao lưu.

## Cài đặt

Chonk cần **macOS 14 trở lên**, chạy trên chip Apple và Intel. Test tự động đã pass trên máy Intel, nhưng chưa có ai dùng app lâu dài trên đó.

1. Tải file `.dmg` mới nhất ở [Releases](../../releases), mở ra và kéo Chonk vào Applications.
2. Mở Chonk từ Applications. Lần đầu macOS sẽ chặn vì bản beta chưa được Apple notarize.
3. Vào **System Settings → Privacy & Security**, kéo xuống và bấm **Open Anyway**.

Nếu không muốn mở app chưa notarize, bạn có thể [tự build](#build-từ-mã-nguồn).

## Tính năng

**Clean up**

- **Overview** quét cả bốn hộp cùng lúc và dọn bằng một nút.
- **Caches**: cache ứng dụng, log, cache trình duyệt (không bao giờ đụng cookie, đăng nhập hay hồ sơ), công cụ lập trình như Xcode, Homebrew, npm, Cargo, Go, Gradle, và phần còn sót lại của app đã gỡ.
- **AI tools**: cache, phiên bản cũ, phiên cũ và model của Claude Code, Codex, Cursor, OpenCode, Gemini CLI, Ollama, LM Studio và Hugging Face.
- **Projects**: thư mục build như `node_modules`, `target`, `.build`, `dist` và `venv`. Mã nguồn của bạn được giữ nguyên.
- **Installers**: ảnh đĩa, gói cài và file nén bộ cài có thể bạn không còn cần.
- **Docker**: build cache, image không dùng và container đã dừng trong Docker Desktop. Volume chỉ để xem, vì có thể chứa database.

**Apps**

- **Installed apps**: gỡ app kèm file của nó, xem bản cập nhật và mục khởi động cùng máy.
- **Slim down**: bỏ mã Intel khỏi app universal trên máy dùng chip Apple.

**Mac**

- **Disk map** cho thấy thư mục nào chiếm chỗ.
- **Monitor** hiện CPU, bộ nhớ, ổ đĩa, mạng, pin và tiến trình.
- **Maintenance** chạy các tác vụ sửa lỗi thường gặp và kiểm tra nhanh tình trạng máy.
- **Tools**: giữ màn hình sáng, khóa bàn phím để lau, kiểm tra điểm chết, ẩn icon Desktop, xem app nào đang dùng mic hoặc camera.

Mặt mèo trên menu bar mở một bảng nhỏ với các số liệu chính.

| Chọn thứ muốn dọn | Hộp đi, mèo ở lại |
|---|---|
| <picture>  <source media="(prefers-color-scheme: dark)" srcset="docs/images/caches-dark.png">  <img src="docs/images/caches-light.png" alt="Màn Caches liệt kê cache theo nhóm"></picture> | <picture>  <source media="(prefers-color-scheme: dark)" srcset="docs/images/cleaned-dark.png">  <img src="docs/images/cleaned-light.png" alt="Màn Overview sau khi dọn: hộp xẹp, mèo vẫn ở đó"></picture> |

## An toàn cho file của bạn

- Mọi thứ chuyển vào **Trash**, trừ khi bạn chọn khác. Dung lượng trở lại sau khi dọn Trash. Riêng Docker không có Trash, nên Chonk luôn hỏi trước khi xóa.
- **Dry run** trong Settings cho xem trước mà không thay đổi file nào.
- Đường dẫn trong **Settings → Protected** không bao giờ bị xóa, thư mục chứa chúng cũng vậy. Nếu không đọc được danh sách này, Chonk dừng và không xóa gì.
- Mỗi file được kiểm tra lại ngay trước khi xóa. Nếu file đã đổi hoặc bị thay thế từ lúc quét, Chonk bỏ qua.
- Phiên AI hoạt động trong 24 giờ gần nhất không bao giờ bị động tới. Dự án thay đổi trong 7 ngày gần nhất và dữ liệu cá nhân của app được gỡ mặc định không được chọn.
- Dọn Docker không bao giờ xóa volume. Volume chỉ mất khi bạn gỡ Docker và chọn xóa cả dữ liệu của nó. Chonk chỉ làm việc với Docker Desktop trên máy này, không bao giờ với server ở xa.
- Mục cần quyền quản trị viên luôn được hỏi riêng.
- Mọi lần dọn được ghi trong **History** và `~/Library/Logs/chonk/operations.log`.

## Quyền

- **Full Disk Access** (không bắt buộc) cho phép Chonk đọc và dọn các thư mục được macOS bảo vệ, như Trash và dữ liệu của một số app. Bật trong **System Settings → Privacy & Security → Full Disk Access** rồi mở lại Chonk. Sau khi cập nhật bản beta, có thể bạn phải bật lại.
- **App Management**: macOS có thể hỏi quyền này khi bạn gỡ hoặc làm nhẹ app khác.
- **Mật khẩu quản trị viên**: chỉ cần cho mục thuộc hệ thống hoặc người dùng khác, và một vài tác vụ bảo trì. macOS hiện hộp thoại mật khẩu của chính nó. Chonk không cài tiến trình chạy nền.

## Quyền riêng tư

Chonk không có tài khoản, quảng cáo hay thu thập dữ liệu, và không tự kết nối mạng. Khi bạn kiểm tra bản cập nhật, app chạy Homebrew và `mas` nếu máy có, và các công cụ đó sẽ lên mạng.

## Gỡ Chonk

Thoát Chonk rồi chuyển `Chonk.app` vào Trash. Muốn xóa cả dữ liệu thì xóa thêm:

- `~/.config/chonk` (đường dẫn được bảo vệ)
- `~/Library/Logs/chonk` (lịch sử dọn)
- `~/Library/Preferences/io.github.14h4i.chonk.plist` (cài đặt)

## Câu hỏi thường gặp

**Sao dung lượng trống không tăng?** Mục trong Trash vẫn chiếm chỗ. Dọn Trash thì dung lượng mới trở lại. Sau khi dọn Docker, macOS có thể mất vài phút mới hiện dung lượng.

**Sao dọn xong vẫn còn mục?** Chonk hiện báo cáo kèm lý do, ví dụ file bị khóa, thiếu quyền hoặc cần quản trị viên.

**Có chạy trên máy Intel không?** Có, trừ Slim down. Tính năng này tự tắt vì app trên máy Intel cần mã Intel.

## Build từ mã nguồn

Cần Xcode 16 trở lên.

```bash
swift test
```

```bash
./scripts/build-app.sh release
```

```bash
open dist/Chonk.app
```

## Đóng góp

Bạn có thể [mở issue](../../issues/new/choose) để báo lỗi hoặc góp ý, và đọc [CONTRIBUTING.md](CONTRIBUTING.md) trước khi gửi pull request. Nếu phát hiện vấn đề bảo mật, hoặc Chonk có thể xóa nhầm file, hãy làm theo [SECURITY.md](SECURITY.md) thay vì mở issue công khai.

## Ghi công

Bộ tính năng của Chonk lấy cảm hứng từ [Mole](https://github.com/tw93/Mole). Chonk là dự án độc lập, không liên kết với Mole và không được Mole bảo trợ.

## Giấy phép

[GPL-3.0](LICENSE)
