Feature: Frontend design system and quality gates
  As a maintainer
  I want a token-based design system and automated checks
  So that the UI is consistent, accessible and fast

  Scenario: Design tokens are the only source of raw colors
    Given the frontend source
    Then only core/styles/tokens.css contains hex, rgb or hsl color literals
    And components use semantic Tailwind utilities mapped from tokens
    And no arbitrary color utilities such as bg-[#...] or text-[#...] exist in components
    And category colors come from a category token map with a neutral fallback

  Scenario: Accessibility
    Then interactive controls have visible focus states and accessible names
    And tables use semantic table markup
    And animations respect prefers-reduced-motion

  Scenario: Quality gates
    Then "npm run lint", "npm run typecheck", "npm run test" and "npm run build" pass
    And the production build stays within the bundle budget (< 150 KB initial JS gzip)
    And Playwright smoke tests cover home, leaderboards and player profile
