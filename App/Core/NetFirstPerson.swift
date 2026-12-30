import Foundation

// First person vs the third-person chase cam for MY guard (LocalView.firstPerson, set by GameSession every frame;
// SceneCamera blends to the chase cam when it is false).
//
// Always third person: knocked down (ragdoll), held, tased, armbarred (pinned), gone.
// Grappling on the floor (Pose.isGround: side control / mount / back, top AND bottom) and every controlled grapple
// position (Pose.isGrappleBottom: clinched, takenDown, sideBottom, mountBottom, backBottom): third person, UNLESS the
// head-bone camera is active (CharCam.headCameraHandlesGround = true, once the skinned model + clips of my guard are
// loaded) AND it handles that pose (CharCam.headCameraPoses: the top positions on the floor, like CharHeadCam.handles;
// the bottoms stay in the chase cam). Everything else (standing, clinch top, takedown shot, armbar top, riding,
// driving...): first person.

/// What the view's head-bone camera can handle (Core can't see the view, so CharHeadCam reports it here).
enum CharCam {
    /// CharHeadCam sets this to true while its stabilized head-bone camera is active for my guard. Default false = chase
    /// cam for ground poses.
    static var headCameraHandlesGround = false
    /// The ground / underneath poses the head camera keeps in first person while it is active.
    static var headCameraPoses: Set<Pose> = [.sideTop, .mountTop, .backTop]
}

enum FirstPersonRule {
    /// First person for this pose of my guard?
    static func wanted(_ p: Pose, headCamera: Bool = CharCam.headCameraHandlesGround) -> Bool {
        switch p {
        case .down, .held, .tased, .pinned, .gone: return false
        default: break
        }
        if p.isGround || p.isGrappleBottom || p == .takenDown { return headCamera && CharCam.headCameraPoses.contains(p) }
        return true
    }
}
