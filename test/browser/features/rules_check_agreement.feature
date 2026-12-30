@agreement_browser
Feature: Agreeing to have words checked, in a browser
  Scenario: An agreement taken back stays taken back when an open page reconnects
    Given I agreed to have my words checked and have my profile open in a browser
    And my browser loses its connection
    And I take my agreement back on another device
    When my browser reconnects
    Then "Let an AI read my messages before they're sent" is shown as off
    And I no longer agree to have my words checked
