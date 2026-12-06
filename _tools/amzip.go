// amzip: 模块内置的 zip 工具（纯静态, Android arm64 可直接运行）
// 子命令:
//   merge <base.zip> <overlay.zip> <out.zip>                    以 base 为底, overlay 同名覆盖
//   pack <dir> <out.zip>                                        递归打包目录
//   edit <in.zip> <out.zip> [--del <entry>]... [--put <entry>=<file>]...
//                                                               替换/新增/删除 zip 条目
package main

import (
	"archive/zip"
	"fmt"
	"image"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"image/png"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

func fail(format string, a ...interface{}) {
	fmt.Fprintf(os.Stderr, format+"\n", a...)
	os.Exit(1)
}

func decodeImage(path string) (image.Image, error) {
	fh, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer fh.Close()
	img, _, err := image.Decode(fh)
	return img, err
}

// bilinearResize 等比缩放适配 W×H（contain, 居中）
func bilinearResize(src image.Image, w, h int) *image.RGBA {
	b := src.Bounds()
	sw, sh := b.Dx(), b.Dy()
	r := float64(w) / float64(sw)
	if float64(h)/float64(sh) < r {
		r = float64(h) / float64(sh)
	}
	dw, dh := int(float64(sw)*r), int(float64(sh)*r)
	if dw < 1 {
		dw = 1
	}
	if dh < 1 {
		dh = 1
	}
	ox, oy := (w-dw)/2, (h-dh)/2
	dst := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < dh; y++ {
		fy := (float64(y) + 0.5) / r - 0.5
		y0 := int(fy)
		dy := fy - float64(y0)
		y1 := y0 + 1
		if y0 < 0 {
			y0 = 0
		}
		if y0 >= sh {
			y0 = sh - 1
		}
		if y1 < 0 {
			y1 = 0
		}
		if y1 >= sh {
			y1 = sh - 1
		}
		for x := 0; x < dw; x++ {
			fx := (float64(x) + 0.5) / r - 0.5
			x0 := int(fx)
			dx := fx - float64(x0)
			x1 := x0 + 1
			if x0 < 0 {
				x0 = 0
			}
			if x0 >= sw {
				x0 = sw - 1
			}
			if x1 < 0 {
				x1 = 0
			}
			if x1 >= sw {
				x1 = sw - 1
			}
			c00 := src.At(b.Min.X+x0, b.Min.Y+y0)
			c01 := src.At(b.Min.X+x1, b.Min.Y+y0)
			c10 := src.At(b.Min.X+x0, b.Min.Y+y1)
			c11 := src.At(b.Min.X+x1, b.Min.Y+y1)
			r00, g00, b00, a00 := c00.RGBA()
			r01, g01, b01, a01 := c01.RGBA()
			r10, g10, b10, a10 := c10.RGBA()
			r11, g11, b11, a11 := c11.RGBA()
			w00 := (1 - dx) * (1 - dy)
			w01 := dx * (1 - dy)
			w10 := (1 - dx) * dy
			w11 := dx * dy
			off := dst.PixOffset(ox+x, oy+y)
			dst.Pix[off+0] = uint8((float64(r00)*w00 + float64(r01)*w01 + float64(r10)*w10 + float64(r11)*w11) / 257.0)
			dst.Pix[off+1] = uint8((float64(g00)*w00 + float64(g01)*w01 + float64(g10)*w10 + float64(g11)*w11) / 257.0)
			dst.Pix[off+2] = uint8((float64(b00)*w00 + float64(b01)*w01 + float64(b10)*w10 + float64(b11)*w11) / 257.0)
			dst.Pix[off+3] = uint8((float64(a00)*w00 + float64(a01)*w01 + float64(a10)*w10 + float64(a11)*w11) / 257.0)
		}
	}
	return dst
}

func doResize(srcPath string, w, h int, outPath string) {
	img, err := decodeImage(srcPath)
	if err != nil {
		fail("decode %s: %v", srcPath, err)
	}
	out, err := os.Create(outPath)
	if err != nil {
		fail("create: %v", err)
	}
	defer out.Close()
	if err := png.Encode(out, bilinearResize(img, w, h)); err != nil {
		fail("encode: %v", err)
	}
}

func doInfo(srcPath string) {
	img, err := decodeImage(srcPath)
	if err != nil {
		fail("decode: %v", err)
	}
	b := img.Bounds()
	fmt.Printf("%d %d\n", b.Dx(), b.Dy())
}

func main() {
	if len(os.Args) < 2 {
		fail("usage: amzip merge|pack|edit ...")
	}
	switch os.Args[1] {
	case "merge":
		if len(os.Args) != 5 {
			fail("usage: amzip merge <base.zip> <overlay.zip> <out.zip>")
		}
		doMerge(os.Args[2], os.Args[3], os.Args[4])
	case "pack":
		if len(os.Args) != 4 {
			fail("usage: amzip pack <dir> <out.zip>")
		}
		doPack(os.Args[2], os.Args[3])
	case "edit":
		if len(os.Args) < 4 {
			fail("usage: amzip edit <in.zip> <out.zip> [--del <entry>] [--put <entry>=<file>]...")
		}
		doEdit(os.Args[2], os.Args[3], os.Args[4:])
	case "resize":
		if len(os.Args) != 6 {
			fail("usage: amzip resize <src> <W> <H> <out.png>")
		}
		w, e1 := strconv.Atoi(os.Args[3])
		h, e2 := strconv.Atoi(os.Args[4])
		if e1 != nil || e2 != nil || w < 1 || h < 1 {
			fail("bad size")
		}
		doResize(os.Args[2], w, h, os.Args[5])
	case "info":
		if len(os.Args) != 3 {
			fail("usage: amzip info <src>")
		}
		doInfo(os.Args[2])
	default:
		fail("unknown cmd: %s", os.Args[1])
	}
}

func openWriter(path string) (*os.File, *zip.Writer) {
	f, err := os.Create(path)
	if err != nil {
		fail("create out: %v", err)
	}
	return f, zip.NewWriter(f)
}

func copyEntry(zw *zip.Writer, f *zip.File) error {
	rc, err := f.Open()
	if err != nil {
		return err
	}
	defer rc.Close()
	hdr := &zip.FileHeader{
		Name:     f.Name,
		Method:   zip.Deflate,
		Modified: f.Modified,
	}
	if f.Mode().IsDir() {
		hdr.SetMode(f.Mode())
	}
	w, err := zw.CreateHeader(hdr)
	if err != nil {
		return err
	}
	_, err = io.Copy(w, rc)
	return err
}

func putEntry(zw *zip.Writer, name, path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	hdr := &zip.FileHeader{Name: name, Method: zip.Deflate}
	w, err := zw.CreateHeader(hdr)
	if err != nil {
		return err
	}
	_, err = w.Write(data)
	return err
}

func doMerge(basePath, overlayPath, outPath string) {
	zb, err := zip.OpenReader(basePath)
	if err != nil {
		fail("open base: %v", err)
	}
	defer zb.Close()
	zo, err := zip.OpenReader(overlayPath)
	if err != nil {
		fail("open overlay: %v", err)
	}
	defer zo.Close()

	overlayNames := make(map[string]bool)
	for _, f := range zo.File {
		overlayNames[f.Name] = true
	}

	out, zw := openWriter(outPath)
	defer out.Close()
	defer zw.Close()

	for _, f := range zb.File {
		if overlayNames[f.Name] {
			continue
		}
		if err := copyEntry(zw, f); err != nil {
			fail("copy %s: %v", f.Name, err)
		}
	}
	for _, f := range zo.File {
		if err := copyEntry(zw, f); err != nil {
			fail("copy %s: %v", f.Name, err)
		}
	}
}

func doPack(dirPath, outPath string) {
	out, zw := openWriter(outPath)
	defer out.Close()
	defer zw.Close()

	err := filepath.Walk(dirPath, func(p string, info os.FileInfo, err error) error {
		if err != nil {
			return err
		}
		if info.IsDir() || p == outPath {
			return nil
		}
		rel, err := filepath.Rel(dirPath, p)
		if err != nil {
			return err
		}
		name := strings.ReplaceAll(rel, "\\", "/")
		data, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		hdr := &zip.FileHeader{Name: name, Method: zip.Deflate, Modified: info.ModTime()}
		w, err := zw.CreateHeader(hdr)
		if err != nil {
			return err
		}
		_, err = w.Write(data)
		return err
	})
	if err != nil {
		fail("pack: %v", err)
	}
}

func doEdit(inPath, outPath string, ops []string) {
	// 解析参数序列: "--del <entry>" / "--put <entry>=<file>" 交替出现
	dels := make(map[string]bool)
	puts := make(map[string]string)
	mode := ""
	for _, op := range ops {
		switch op {
		case "--del":
			mode = "del"
			continue
		case "--put":
			mode = "put"
			continue
		}
		switch mode {
		case "del":
			dels[op] = true
			mode = ""
		case "put":
			kv := strings.SplitN(op, "=", 2)
			if len(kv) != 2 {
				fail("bad --put value: %s", op)
			}
			puts[kv[0]] = kv[1]
			mode = ""
		}
	}

	zin, err := zip.OpenReader(inPath)
	if err != nil {
		fail("open in: %v", err)
	}
	defer zin.Close()

	seen := make(map[string]bool)
	out, zw := openWriter(outPath)
	defer out.Close()
	defer zw.Close()

	for _, f := range zin.File {
		if dels[f.Name] {
			continue
		}
		if p, ok := puts[f.Name]; ok {
			if err := putEntry(zw, f.Name, p); err != nil {
				fail("put %s: %v", f.Name, err)
			}
			seen[f.Name] = true
			continue
		}
		if err := copyEntry(zw, f); err != nil {
			fail("copy %s: %v", f.Name, err)
		}
	}
	for name, p := range puts {
		if seen[name] {
			continue
		}
		if err := putEntry(zw, name, p); err != nil {
			fail("put %s: %v", name, err)
		}
	}
}
