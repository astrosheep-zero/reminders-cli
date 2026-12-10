import Foundation
import Darwin
import ReminderCore
import ReminderRuntime
import ReminderNative

func worker() -> Int32 {
    do {
        let channel = try WorkerChannel(buildID: BuildIdentity.current)
        let request = try JSONDecoder().decode(WorkerRequest.self, from: channel.readRequest())
        let composition = WorkerComposition(
            backend: { NativeReminderBackend() },
            diagnose: { allowProbe in
                Doctor.diagnose(authorization: NativeReminderBackend.authorizationStatus(), capabilities: NativeReminderBackend.capabilities(), allowProbe: allowProbe) {
                    _ = try NativeReminderBackend().reminder(id: "00000000-0000-0000-0000-000000000000")
                }
            },
            authorize: {
                guard try NativeReminderBackend.requestAuthorization(timeout: NativeReminderBackend.setupPromptTimeout) else {
                    throw Failure(.permission, NativeReminderBackend.accessDeniedMessage)
                }
            }
        )
        let response = composition.execute(request, beforeMutation: { try channel.mutationStarted() })
        try channel.finish(result: workerPayload(response))
        return 0
    } catch {
        // Do not emit a definite-failure Core envelope after a possible save/authorization change.
        writeError("Worker channel stopped: \(error)\n")
        return 6
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
exit(arguments == ["--worker"] ? worker() : frontend(arguments))
