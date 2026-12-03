package bridge

import (
	stdjson "encoding/json"
	"errors"
	"sync"

	"github.com/sagernet/sing-box/experimental/libbox"
)

// ════════════════════════════════════════════════════════════════════
// Network Extension 模式
//
// libbox 的 PlatformInterface 有 25 个方法，CommandServerHandler 有 7 个。
// 让 Swift 全部实现既冗长又容易错，所以这里在 Go 侧把它们全部 stub 掉，
// 只把真正需要跨到 Swift 的三件事暴露出去：
//   - OpenTun       ：拿 TUN 文件描述符（必须由扩展进程提供）
//   - ServiceStatus ：把服务状态回传 UI
//   - GetTunFd      ：辅助函数
// ════════════════════════════════════════════════════════════════════

// TunBridge 由 Swift 实现。
type TunBridge interface {
	// OpenTun 收到的是 tun 配置的 JSON（地址 / 路由 / MTU / DNS），
	// 返回值是 utun 的文件描述符。
	OpenTun(optionsJSON string) (int32, error)
	// ServiceStatus 把内核状态推给 UI（0 停止 / 1 启动中 / 2 运行中 / 3 失败）。
	ServiceStatus(status int32, message string)
}

// ── tun 配置的 JSON 结构 ──────────────────────────────────────────

type prefixJSON struct {
	Address string `json:"address"`
	Prefix  int32  `json:"prefix"`
}

type tunConfigJSON struct {
	MTU               int32        `json:"mtu"`
	AutoRoute         bool         `json:"auto_route"`
	StrictRoute       bool         `json:"strict_route"`
	Inet4Address      []prefixJSON `json:"inet4_address"`
	Inet6Address      []prefixJSON `json:"inet6_address"`
	Inet4RouteAddress []prefixJSON `json:"inet4_route_address"`
	Inet6RouteAddress []prefixJSON `json:"inet6_route_address"`
	Inet4RouteRange   []prefixJSON `json:"inet4_route_range"`
	Inet6RouteRange   []prefixJSON `json:"inet6_route_range"`
	DNSServers        []string     `json:"dns_servers"`
}

func collectPrefixes(iterator libbox.RoutePrefixIterator) []prefixJSON {
	result := make([]prefixJSON, 0, 8)
	if iterator == nil {
		return result
	}
	for iterator.HasNext() {
		prefix := iterator.Next()
		if prefix == nil {
			continue
		}
		result = append(result, prefixJSON{Address: prefix.Address(), Prefix: prefix.Prefix()})
	}
	return result
}

func marshalTunConfig(options libbox.TunOptions) (string, error) {
	config := tunConfigJSON{
		MTU:               options.GetMTU(),
		AutoRoute:         options.GetAutoRoute(),
		StrictRoute:       options.GetStrictRoute(),
		Inet4Address:      collectPrefixes(options.GetInet4Address()),
		Inet6Address:      collectPrefixes(options.GetInet6Address()),
		Inet4RouteAddress: collectPrefixes(options.GetInet4RouteAddress()),
		Inet6RouteAddress: collectPrefixes(options.GetInet6RouteAddress()),
		Inet4RouteRange:   collectPrefixes(options.GetInet4RouteRange()),
		Inet6RouteRange:   collectPrefixes(options.GetInet6RouteRange()),
	}

	if servers, err := options.GetDNSServerAddress(); err == nil && servers != nil {
		config.DNSServers = make([]string, 0, 4)
		for servers.HasNext() {
			config.DNSServers = append(config.DNSServers, servers.Next())
		}
	}

	payload, err := stdjson.Marshal(config)
	if err != nil {
		return "", err
	}
	return string(payload), nil
}

// ── libbox.PlatformInterface 的桩实现 ─────────────────────────────

type platformStub struct {
	bridge TunBridge
}

func (p *platformStub) LocalDNSTransport() libbox.LocalDNSTransport { return nil }

func (p *platformStub) UsePlatformAutoDetectInterfaceControl() bool { return false }

func (p *platformStub) AutoDetectInterfaceControl(fd int32) error {
	return errors.New("unsupported")
}

func (p *platformStub) OpenTun(options libbox.TunOptions) (int32, error) {
	payload, err := marshalTunConfig(options)
	if err != nil {
		return -1, err
	}
	return p.bridge.OpenTun(payload)
}

func (p *platformStub) FindConnectionOwner(ipProtocol int32, sourceAddress string, sourcePort int32, destinationAddress string, destinationPort int32) (*libbox.ConnectionOwner, error) {
	return nil, errors.New("unsupported")
}

func (p *platformStub) StartDefaultInterfaceMonitor(listener libbox.InterfaceUpdateListener) error {
	return nil
}

func (p *platformStub) CloseDefaultInterfaceMonitor(listener libbox.InterfaceUpdateListener) error {
	return nil
}

func (p *platformStub) GetInterfaces() (libbox.NetworkInterfaceIterator, error) {
	return nil, errors.New("unsupported")
}

func (p *platformStub) UnderNetworkExtension() bool { return true }

func (p *platformStub) IncludeAllNetworks() bool { return false }

func (p *platformStub) ReadWIFIState() *libbox.WIFIState { return nil }

func (p *platformStub) ClearDNSCache() {}

func (p *platformStub) SendNotification(notification *libbox.Notification) error { return nil }

func (p *platformStub) CancelNotification(identifier string, typeID int32) error { return nil }

func (p *platformStub) StartNeighborMonitor(listener libbox.NeighborUpdateListener) error { return nil }

func (p *platformStub) CloseNeighborMonitor(listener libbox.NeighborUpdateListener) error { return nil }

func (p *platformStub) RegisterMyInterface(name string) {}

func (p *platformStub) UsePlatformShell() bool { return false }

func (p *platformStub) CheckPlatformShell() error { return errors.New("unsupported") }

func (p *platformStub) OpenShellSession(user *libbox.PlatformUser, command string, environ libbox.StringIterator, term string, rows int32, cols int32) (libbox.ShellSession, error) {
	return nil, errors.New("unsupported")
}

func (p *platformStub) LookupUser(username string) (*libbox.PlatformUser, error) {
	return nil, errors.New("unsupported")
}

func (p *platformStub) LookupSFTPServer() (string, error) { return "", errors.New("unsupported") }

func (p *platformStub) ReadSystemSSHHostKey() (string, error) { return "", errors.New("unsupported") }

func (p *platformStub) TailscaleHostname() string { return "" }

func (p *platformStub) UsePlatformBridge() bool { return false }

func (p *platformStub) CreateBridge(options *libbox.BridgeOptions) (libbox.BridgeSession, error) {
	return nil, errors.New("unsupported")
}

// ── libbox.CommandServerHandler 的桩实现 ──────────────────────────

type handlerStub struct {
	bridge TunBridge
}

func (h *handlerStub) ServiceStop() error { return nil }

func (h *handlerStub) ServiceReload() error { return nil }

func (h *handlerStub) GetSystemProxyStatus() (*libbox.SystemProxyStatus, error) {
	return &libbox.SystemProxyStatus{Available: false, Enabled: false}, nil
}

func (h *handlerStub) SetSystemProxyEnabled(enabled bool) error {
	return errors.New("unsupported")
}

func (h *handlerStub) TriggerNativeCrash() error { return errors.New("unsupported") }

func (h *handlerStub) WriteDebugMessage(message string) {}

func (h *handlerStub) ConnectSSHAgent() (int32, error) { return -1, errors.New("unsupported") }

// ── 空的字符串迭代器（OverrideOptions 需要非 nil）────────────────

type emptyStringIterator struct{}

func (e *emptyStringIterator) Len() int32   { return 0 }
func (e *emptyStringIterator) HasNext() bool { return false }
func (e *emptyStringIterator) Next() string  { return "" }

// ── 对外接口 ─────────────────────────────────────────────────────

var (
	tunnelMu     sync.Mutex
	tunnelServer *libbox.CommandServer
)

// SetupExtension 配置 libbox 的路径与运行参数，必须在 StartTunnel 之前调用一次。
func SetupExtension(basePath string, workingPath string, tempPath string, appVersion string) error {
	return libbox.Setup(&libbox.SetupOptions{
		BasePath:         basePath,
		WorkingPath:      workingPath,
		TempPath:         tempPath,
		LogMaxLines:      200,
		Debug:            false,
		AppVersion:       appVersion,
		AppMarketingVersion: appVersion,
		CrashReportSource: "extension",
		OomKillerEnabled: false,
		PowerReportEnabled: false,
	})
}

// GetTunFileDescriptor 扫描本进程的文件描述符，找到系统刚创建的 utun。
func GetTunFileDescriptor() int32 {
	return libbox.GetTunnelFileDescriptor()
}

// StartTunnel 用一份包含 tun 入站的配置启动内核。
func StartTunnel(configJSON string, bridge TunBridge) error {
	tunnelMu.Lock()
	defer tunnelMu.Unlock()

	if tunnelServer != nil {
		return errors.New("tunnel already running")
	}

	server, err := libbox.NewCommandServer(
		&handlerStub{bridge: bridge},
		&platformStub{bridge: bridge},
	)
	if err != nil {
		return err
	}

	if err := server.Start(); err != nil {
		server.Close()
		return err
	}

	if err := server.StartOrReloadService(configJSON, &libbox.OverrideOptions{
		AutoRedirect:   false,
		IncludePackage: &emptyStringIterator{},
		ExcludePackage: &emptyStringIterator{},
	}); err != nil {
		server.Close()
		return err
	}

	tunnelServer = server
	bridge.ServiceStatus(2, "started")
	return nil
}

// StopTunnel 关闭内核并释放 TUN。
func StopTunnel() {
	tunnelMu.Lock()
	defer tunnelMu.Unlock()

	if tunnelServer == nil {
		return
	}
	tunnelServer.CloseService()
	tunnelServer.Close()
	tunnelServer = nil
}
