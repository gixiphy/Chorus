import Foundation

// These closures must stay out of main.swift: top-level code there is MainActor, and Dispatch traps when the state queue or the sleep callback runs off the main thread.

func startFanHelperStateQueue(
    service: FanHelperService,
    queue: DispatchQueue
) -> [any DispatchSourceProtocol] {
    queue.sync {
        service.start()
    }

    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now(), repeating: .milliseconds(100))
    timer.setEventHandler {
        service.tick()
    }
    timer.resume()

    signal(SIGTERM, SIG_IGN)
    let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
    termination.setEventHandler {
        service.terminate()
    }
    termination.resume()

    return [timer, termination]
}

func releaseFansBeforeSleep(service: FanHelperService, queue: DispatchQueue) {
    queue.sync {
        service.willSleep()
        let deadline = MonotonicTime.seconds() + 20
        while MonotonicTime.seconds() < deadline {
            service.tick()
            let status = service.status(connection: 0)
            if status.phase != .handingBack || status.recovery == .unconfirmed { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}
