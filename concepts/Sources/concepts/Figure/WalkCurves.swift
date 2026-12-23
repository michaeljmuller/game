// Written by: concepts figure fit. Do not edit.
// The average walk of 8 people, from the Carnegie Mellon motion capture database. See docs/third-party.md.
// Angles in degrees and distances in millimetres, as Figure.measure defines them. The right heel lands at phase 0.

enum WalkCurves {
    static let sway = Wave(mid: 0.00, c: [-18.79, 0.00, -2.35, 0.00, 0.18], s: [18.88, 0.00, -1.48, 0.00, -0.47])
    static let bounce = Wave(mid: 802.98, c: [0.00, -6.22, 0.00, 2.34, 0.00], s: [0.00, -9.32, 0.00, -2.59, 0.00])
    static let surge = Wave(mid: 13.57, c: [0.00, -10.63, 0.00, -2.20, 0.00], s: [0.00, 9.06, 0.00, -0.79, 0.00])
    static let hipTurn = Wave(mid: 0.00, c: [3.75, 0.00, 0.37, 0.00, 0.25], s: [2.11, 0.00, -0.28, 0.00, 0.21])
    static let hipDrop = Wave(mid: 0.00, c: [-3.52, 0.00, -1.01, 0.00, 0.12], s: [1.93, 0.00, -0.68, 0.00, -0.21])
    static let chestTurn = Wave(mid: 0.00, c: [-2.41, 0.00, 0.62, 0.00, 0.04], s: [-0.33, 0.00, -0.40, 0.00, 0.07])
    static let chestDrop = Wave(mid: 0.00, c: [-1.05, 0.00, 0.38, 0.00, 0.03], s: [-1.70, 0.00, -0.03, 0.00, -0.01])
    static let chestSide = Wave(mid: 0.00, c: [-0.23, 0.00, -0.47, 0.00, -0.03], s: [1.40, 0.00, 0.01, 0.00, -0.08])
    static let chestLean = Wave(mid: -1.76, c: [0.00, 0.65, 0.00, 0.21, 0.00], s: [0.00, -0.50, 0.00, 0.07, 0.00])
    static let headTurn = Wave(mid: 0.00, c: [1.41, 0.00, 0.01, 0.00, 0.02], s: [0.98, 0.00, 0.36, 0.00, 0.23])
    static let headNod = Wave(mid: -13.46, c: [0.00, -0.17, 0.00, 0.07, 0.00], s: [0.00, 1.00, 0.00, -0.10, 0.00])
    static let headRoll = Wave(mid: 10.50, c: [0.00, 0.77, 0.00, -0.13, 0.00], s: [0.00, -3.30, 0.00, 0.36, 0.00])
    static let arm = Wave(mid: -5.22, c: [-12.64, 0.32, -0.87, 0.09, -0.08], s: [-2.02, -0.47, -0.08, 0.17, -0.15])
    static let armOut = Wave(mid: 2.70, c: [-5.03, 0.63, 0.02, -0.01, 0.03], s: [-1.87, -0.11, -0.13, 0.02, -0.02])
    static let elbow = Wave(mid: 28.73, c: [-11.74, 2.37, 0.87, -0.12, 0.12], s: [-4.92, 0.04, -0.00, -0.40, 0.18])
    static let wrist = Wave(mid: -0.05, c: [-2.69, 0.69, 0.13, 0.20, 0.07], s: [-1.37, 0.48, -0.08, 0.23, 0.15])
    static let thigh = Wave(mid: 12.25, c: [23.76, -4.16, -0.26, -0.67, -0.31], s: [2.83, -4.53, 2.43, -0.26, 0.09])
    static let knee = Wave(mid: 34.53, c: [6.64, -18.20, -1.46, -2.27, -0.79], s: [-14.91, -3.03, 5.66, -0.19, 0.48])
    static let foot = Wave(mid: -26.09, c: [16.43, 18.05, 0.11, 2.35, 1.97], s: [23.92, -7.84, -4.42, 1.43, -0.70])
    static let lift = Wave(mid: 68.56, c: [-12.82, -33.63, 6.01, 6.38, 1.89], s: [-64.42, 8.79, 14.24, -1.46, -1.57])
    static let reach = Wave(mid: -70.29, c: [279.88, 60.79, 13.92, 10.86, 1.02], s: [132.11, -33.61, -0.51, -5.44, -3.35])
    static let wide = Wave(mid: 51.48, c: [21.41, -0.11, 5.30, -0.79, -0.29], s: [-24.19, 3.07, -0.66, -1.39, 0.02])
}
