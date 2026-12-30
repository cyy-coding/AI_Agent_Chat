import Foundation

@MainActor
final class TextRevealScheduler {
    private var task: Task<Void, Never>?

    func start(message: MessageState, onDrained: @escaping @MainActor () -> Void) {
        cancel()
        task = Task {
            var remainingDrainFrames = 9
            while !Task.isCancelled {
                for block in message.blocks {
                    let count = message.phase == .revealing
                        ? max(1, (block.remainingCount + remainingDrainFrames - 1) / remainingDrainFrames)
                        : max(2, block.remainingCount / 12)
                    block.reveal(count: count)
                }
                if message.phase == .revealing { remainingDrainFrames = max(1, remainingDrainFrames - 1) }
                if message.phase == .revealing,
                   message.blocks.allSatisfy({ $0.remainingCount == 0 }) {
                    onDrained()
                    return
                }
                do { try await Task.sleep(for: .milliseconds(33)) }
                catch { return }
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
