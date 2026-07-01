package main

import (
	"bufio"
	"fmt"
	"os"
	"os/user"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// 系统信息结构体
type SystemInfo struct {
	Timestamp string `json:"timestamp"`
	Hostname  string `json:"hostname"`
	OS        string `json:"os"`
	Arch      string `json:"arch"`
	UserName  string `json:"user"`
	CPU       CPUInfo     `json:"cpu"`
	Memory    MemoryInfo  `json:"memory"`
	Disk      DiskInfo    `json:"disk"`
	Load      LoadInfo    `json:"load"`
	Uptime    string      `json:"uptime"`
	Process   ProcessInfo `json:"process"`
}

// CPU 信息
type CPUInfo struct {
	LogicalCores  int     `json:"logical_cores"`
	PhysicalCores int     `json:"physical_cores"`
	Model         string  `json:"model"`
	UsagePercent  float64 `json:"usage_percent"`
}

// 内存信息 (单位: MB)
type MemoryInfo struct {
	TotalMB      uint64  `json:"total_mb"`
	UsedMB       uint64  `json:"used_mb"`
	FreeMB       uint64  `json:"free_mb"`
	AvailableMB  uint64  `json:"available_mb"`
	CachedMB     uint64  `json:"cached_mb"`
	UsagePercent float64 `json:"usage_percent"`
}

// 磁盘信息 (单位: GB)
type DiskInfo struct {
	TotalGB      float64 `json:"total_gb"`
	UsedGB       float64 `json:"used_gb"`
	FreeGB       float64 `json:"free_gb"`
	UsagePercent float64 `json:"usage_percent"`
	MountPoint   string  `json:"mount_point"`
}

// 负载信息
type LoadInfo struct {
	Load1  float64 `json:"load_1"`
	Load5  float64 `json:"load_5"`
	Load15 float64 `json:"load_15"`
}

// 进程信息
type ProcessInfo struct {
	PID        int    `json:"pid"`
	GoVersion  string `json:"go_version"`
	GoRoutines int    `json:"goroutines"`
	GoMaxProcs int    `json:"gomaxprocs"`
}

// 获取系统信息
func getSystemInfo() SystemInfo {
	host, _ := os.Hostname()

	username := "unknown"
	if u, err := user.Current(); err == nil {
		username = u.Username
	}

	info := SystemInfo{
		Timestamp: time.Now().Format(time.RFC3339),
		Hostname:  host,
		OS:        runtime.GOOS,
		Arch:      runtime.GOARCH,
		UserName:  username,
		CPU:       getCPUInfo(),
		Memory:    getMemoryInfo(),
		Disk:      getDiskInfo(),
		Load:      getLoadInfo(),
		Uptime:    getUptime(),
		Process: ProcessInfo{
			PID:        os.Getpid(),
			GoVersion:  runtime.Version(),
			GoRoutines: runtime.NumGoroutine(),
			GoMaxProcs: runtime.GOMAXPROCS(0),
		},
	}
	return info
}

// CPU 信息（通过 /proc 采集，Linux 专用）
func getCPUInfo() CPUInfo {
	ci := CPUInfo{
		LogicalCores:  runtime.NumCPU(),
		PhysicalCores: runtime.NumCPU(),
	}

	// 解析 /proc/cpuinfo 获取型号和物理核数
	f, err := os.Open("/proc/cpuinfo")
	if err == nil {
		defer f.Close()
		scanner := bufio.NewScanner(f)
		physicalIds := map[string]bool{}
		for scanner.Scan() {
			line := scanner.Text()
			if strings.HasPrefix(line, "model name") {
				parts := strings.SplitN(line, ":", 2)
				if len(parts) == 2 && ci.Model == "" {
					ci.Model = strings.TrimSpace(parts[1])
				}
			}
			if strings.HasPrefix(line, "physical id") {
				parts := strings.SplitN(line, ":", 2)
				if len(parts) == 2 {
					physicalIds[strings.TrimSpace(parts[1])] = true
				}
			}
		}
		if len(physicalIds) > 0 {
			ci.PhysicalCores = len(physicalIds)
		}
	}

	// CPU 使用率：通过两次采样 /proc/stat 计算
	ci.UsagePercent = getCPUUsagePercent()
	return ci
}

// 计算 CPU 使用率（两次采样间隔约 100ms）
func getCPUUsagePercent() float64 {
 idle1, total1 := readCPUStat()
	if total1 == 0 {
		return 0
	}
	time.Sleep(100 * time.Millisecond)
	idle2, total2 := readCPUStat()
	if total2 <= total1 {
		return 0
	}
	idleDelta := float64(idle2 - idle1)
	totalDelta := float64(total2 - total1)
	return (1 - idleDelta/totalDelta) * 100
}

// 读取 /proc/stat 的 CPU 总 idle 和 total jiffies
func readCPUStat() (idle uint64, total uint64) {
	f, err := os.Open("/proc/stat")
	if err != nil {
		return 0, 0
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	if scanner.Scan() {
		line := scanner.Text()
		if strings.HasPrefix(line, "cpu ") {
			fields := strings.Fields(line)
			// fields: cpu user nice system idle iowait irq softirq steal ...
			if len(fields) >= 5 {
				var vals []uint64
				for i := 1; i < len(fields); i++ {
					if v, err := strconv.ParseUint(fields[i], 10, 64); err == nil {
						vals = append(vals, v)
					}
				}
				if len(vals) >= 4 {
					idle = vals[3]
					if len(vals) >= 5 {
						idle += vals[4] // iowait
					}
					for _, v := range vals {
						total += v
					}
				}
			}
		}
	}
	return
}

// 内存信息（通过 /proc/meminfo）
func getMemoryInfo() MemoryInfo {
	mi := MemoryInfo{}
	f, err := os.Open("/proc/meminfo")
	if err != nil {
		return mi
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	var memTotal, memFree, memAvailable, cached, buffers uint64
	for scanner.Scan() {
		line := scanner.Text()
		parts := strings.Fields(line)
		if len(parts) < 2 {
			continue
		}
		val, _ := strconv.ParseUint(parts[1], 10, 64)
		switch parts[0] {
		case "MemTotal:":
			memTotal = val
		case "MemFree:":
			memFree = val
		case "MemAvailable:":
			memAvailable = val
		case "Cached:":
			cached = val
		case "Buffers:":
			buffers = val
		}
	}
	// /proc/meminfo 单位是 kB
	mi.TotalMB = memTotal / 1024
	mi.FreeMB = memFree / 1024
	mi.AvailableMB = memAvailable / 1024
	mi.CachedMB = (cached + buffers) / 1024
	mi.UsedMB = mi.TotalMB - mi.AvailableMB
	if mi.TotalMB > 0 {
		mi.UsagePercent = float64(mi.UsedMB) / float64(mi.TotalMB) * 100
	}
	return mi
}

// 磁盘信息（根分区 statfs）
func getDiskInfo() DiskInfo {
	di := DiskInfo{MountPoint: "/"}
	var stat syscall.Statfs_t
	if err := syscall.Statfs("/", &stat); err != nil {
		return di
	}
	totalBytes := stat.Blocks * uint64(stat.Bsize)
	freeBytes := stat.Bfree * uint64(stat.Bsize)
	availBytes := stat.Bavail * uint64(stat.Bsize)
	usedBytes := totalBytes - freeBytes

	di.TotalGB = float64(totalBytes) / 1024 / 1024 / 1024
	di.FreeGB = float64(availBytes) / 1024 / 1024 / 1024
	di.UsedGB = float64(usedBytes) / 1024 / 1024 / 1024
	if totalBytes > 0 {
		di.UsagePercent = float64(usedBytes) / float64(totalBytes) * 100
	}
	return di
}

// 负载信息（/proc/loadavg）
func getLoadInfo() LoadInfo {
	li := LoadInfo{}
	f, err := os.Open("/proc/loadavg")
	if err != nil {
		return li
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	if scanner.Scan() {
		fields := strings.Fields(scanner.Text())
		if len(fields) >= 3 {
			li.Load1, _ = strconv.ParseFloat(fields[0], 64)
			li.Load5, _ = strconv.ParseFloat(fields[1], 64)
			li.Load15, _ = strconv.ParseFloat(fields[2], 64)
		}
	}
	return li
}

// 系统启动时长（/proc/uptime）
func getUptime() string {
	f, err := os.Open("/proc/uptime")
	if err != nil {
		return "unknown"
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	if scanner.Scan() {
		fields := strings.Fields(scanner.Text())
		if len(fields) >= 1 {
			secs, _ := strconv.ParseFloat(fields[0], 64)
			d := int(secs) / 86400
			h := int(secs) % 86400 / 3600
			m := int(secs) % 3600 / 60
			s := int(secs) % 60
			return fmt.Sprintf("%dd %dh %dm %ds", d, h, m, s)
		}
	}
	return "unknown"
}
