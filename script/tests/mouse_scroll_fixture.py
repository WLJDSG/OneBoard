"""Standalone scroll probes use the real service without launching host processes."""

def runtime_stubs():
    return r'''
@MainActor enum BasicInteractionRuntime { static let role: Int? = 1 }
@MainActor final class BasicInteractionHost {
 static let shared = BasicInteractionHost()
 enum Role { case scroll }
 func configureMouse(_ value: MouseScrollConfiguration) {}
 func stop(_ role: Role) {}
}
'''
