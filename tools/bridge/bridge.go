// Package bridge exposes a minimal sing-box control surface to Swift via gomobile.
//
// It is deliberately tiny: gomobile can only bind simple signatures, so the whole
// configuration travels as a JSON string (the same format `sing-box run` accepts).
package bridge

import (
	"context"
	"errors"
	"sync"

	box "github.com/sagernet/sing-box"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/json"
)

var (
	mu       sync.Mutex
	instance *box.Box
	cancel   context.CancelFunc
)

// newContext wires up every protocol / DNS / certificate registry sing-box ships with,
// so a config can reference any inbound or outbound type without extra registration.
func newContext() context.Context {
	return box.Context(
		context.Background(),
		include.InboundRegistry(),
		include.OutboundRegistry(),
		include.EndpointRegistry(),
		include.DNSTransportRegistry(),
		include.ServiceRegistry(),
		include.CertificateProviderRegistry(),
	)
}

// Start boots a full sing-box instance from a JSON configuration.
func Start(configJSON string) error {
	mu.Lock()
	defer mu.Unlock()

	if instance != nil {
		return errors.New("sing-box is already running")
	}

	ctx := newContext()
	options, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(configJSON))
	if err != nil {
		return err
	}

	runCtx, cancelFunc := context.WithCancel(ctx)
	created, err := box.New(box.Options{Context: runCtx, Options: options})
	if err != nil {
		cancelFunc()
		return err
	}

	if err := created.Start(); err != nil {
		_ = created.Close()
		cancelFunc()
		return err
	}

	instance = created
	cancel = cancelFunc
	return nil
}

// Stop shuts the instance down and releases its listening sockets.
func Stop() {
	mu.Lock()
	defer mu.Unlock()

	if instance == nil {
		return
	}
	_ = instance.Close()
	instance = nil
	if cancel != nil {
		cancel()
		cancel = nil
	}
}

// IsRunning reports whether an instance is currently up.
func IsRunning() bool {
	mu.Lock()
	defer mu.Unlock()
	return instance != nil
}

// Check parses a configuration without starting it, for validating form input.
func Check(configJSON string) error {
	_, err := json.UnmarshalExtendedContext[option.Options](newContext(), []byte(configJSON))
	return err
}

// Version returns the embedded sing-box version.
func Version() string {
	return C.Version
}
